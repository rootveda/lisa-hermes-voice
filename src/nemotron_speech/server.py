"""WebSocket ASR server for Nemotron-Speech with true incremental streaming."""

import asyncio
import argparse
import hashlib
import json
import os
import re
from dataclasses import dataclass, field
from typing import Any, Optional

import numpy as np
import torch
from aiohttp import web, WSMsgType
from loguru import logger

from nemotron_speech.asr_locales import (
    is_multilingual_model_id,
    left_context_frames,
    normalize_target_lang,
)

# Enable debug logging with DEBUG_ASR=1
DEBUG_ASR = os.environ.get("DEBUG_ASR", "0") == "1"

# Default model - HuggingFace model name (auto-downloads) or local .nemo path
DEFAULT_MODEL = "nvidia/nemotron-3.5-asr-streaming-0.6b"

# Right context options for att_context_size=[left, X] (80ms frames)
RIGHT_CONTEXT_OPTIONS = {
    0: "~80ms ultra-low latency",
    1: "~160ms low latency (recommended)",
    3: "~320ms",
    6: "~560ms balanced",
    13: "~1.12s highest accuracy",
}

# Fallback when model decoding API lacks set_strip_lang_tags
_LANG_TAG_RE = re.compile(r"\s*<[a-z]{2}-[A-Z]{2}>\s*$")


def _hash_audio(audio: np.ndarray) -> str:
    """Get short hash of audio array for debugging."""
    if audio is None or len(audio) == 0:
        return "empty"
    return hashlib.md5(audio.tobytes()).hexdigest()[:8]


def _strip_lang_tag(text: str) -> str:
    return _LANG_TAG_RE.sub("", text).rstrip()


@dataclass
class ASRSession:
    """Per-connection session state with caches for true incremental streaming."""

    id: str
    websocket: Any

    # Accumulated audio buffer (all audio received so far)
    accumulated_audio: Optional[np.ndarray] = None

    # Number of mel frames already emitted to encoder
    emitted_frames: int = 0

    # Encoder cache state
    cache_last_channel: Optional[torch.Tensor] = None
    cache_last_time: Optional[torch.Tensor] = None
    cache_last_channel_len: Optional[torch.Tensor] = None

    # Decoder state
    previous_hypotheses: Any = None
    pred_out_stream: Any = None

    # Current transcription (model's cumulative output)
    current_text: str = ""

    # Last text emitted to client on hard reset (for server-side deduplication)
    last_emitted_text: str = ""

    # Audio overlap buffer for mid-utterance reset continuity
    overlap_buffer: Optional[np.ndarray] = None

    # Nemotron 3.5 language prompt (per session)
    target_lang: str = "en-US"
    prompt_applied: bool = False


class ASRServer:
    """WebSocket server for streaming ASR with true incremental processing."""

    def __init__(
        self,
        model: str,
        host: str = "0.0.0.0",
        port: int = 8080,
        right_context: int = 1,
        default_target_lang: str = "en-US",
        strip_lang_tags: bool = True,
    ):
        self.model_name_or_path = model
        self.host = host
        self.port = port
        self.right_context = right_context
        self.default_target_lang = default_target_lang
        self.strip_lang_tags = strip_lang_tags
        self.model = None
        self.sample_rate = 16000
        self.multilingual = is_multilingual_model_id(model)
        self.left_context = left_context_frames(model)

        self.inference_lock = asyncio.Lock()
        self.sessions: dict[str, ASRSession] = {}
        self.model_loaded = False

        self.shift_frames = None
        self.pre_encode_cache_size = None
        self.hop_samples = None
        self.overlap_samples = None

    def _apply_session_prompt(self, session: ASRSession):
        """Set language-ID prompt on shared model (caller must hold inference_lock)."""
        if not self.multilingual or not hasattr(self.model, "set_inference_prompt"):
            return
        if session.prompt_applied and session.target_lang == getattr(self, "_active_prompt_lang", None):
            return
        self.model.set_inference_prompt(session.target_lang)
        self._active_prompt_lang = session.target_lang
        session.prompt_applied = True
        if hasattr(self.model, "decoding") and hasattr(self.model.decoding, "set_strip_lang_tags"):
            self.model.decoding.set_strip_lang_tags(self.strip_lang_tags)
        logger.debug(f"Session {session.id}: set_inference_prompt({session.target_lang})")

    def _format_transcript(self, text: str) -> str:
        if not text:
            return text
        if self.strip_lang_tags and self.multilingual:
            if hasattr(self.model, "decoding"):
                return text
            return _strip_lang_tag(text)
        return text

    def load_model(self):
        """Load the NeMo ASR model with streaming configuration."""
        import nemo.collections.asr as nemo_asr
        from omegaconf import OmegaConf

        is_local_file = (
            self.model_name_or_path.endswith('.nemo') or
            os.path.exists(self.model_name_or_path)
        )

        if is_local_file:
            logger.info(f"Loading model from local file: {self.model_name_or_path}")
            self.model = nemo_asr.models.ASRModel.restore_from(
                self.model_name_or_path, map_location='cpu'
            )
        else:
            logger.info(f"Loading model from HuggingFace: {self.model_name_or_path}")
            self.model = nemo_asr.models.ASRModel.from_pretrained(
                self.model_name_or_path, map_location='cpu'
            )
        self.model = self.model.cuda()
        self.multilingual = is_multilingual_model_id(self.model_name_or_path) or hasattr(
            self.model, "set_inference_prompt"
        )
        self.left_context = left_context_frames(self.model_name_or_path)

        att_size = [self.left_context, self.right_context]
        logger.info(
            f"Setting att_context_size={att_size} "
            f"({RIGHT_CONTEXT_OPTIONS.get(self.right_context, 'custom')})"
        )
        self.model.encoder.set_default_att_context_size(att_size)

        logger.info("Configuring greedy decoding for Blackwell compatibility...")
        self.model.change_decoding_strategy(
            decoding_cfg=OmegaConf.create({
                'strategy': 'greedy',
                'greedy': {
                    'max_symbols': 10,
                    'loop_labels': False,
                    'use_cuda_graph_decoder': False,
                }
            })
        )
        self.model.eval()
        self.model.preprocessor.featurizer.dither = 0.0

        if self.multilingual and hasattr(self.model, "set_inference_prompt"):
            try:
                lang = normalize_target_lang(self.default_target_lang)
            except ValueError:
                lang = "en-US"
            self.model.set_inference_prompt(lang)
            self._active_prompt_lang = lang
            if hasattr(self.model, "decoding") and hasattr(self.model.decoding, "set_strip_lang_tags"):
                self.model.decoding.set_strip_lang_tags(self.strip_lang_tags)
            logger.info(f"Multilingual ASR: default target_lang={lang}, strip_lang_tags={self.strip_lang_tags}")

        scfg = self.model.encoder.streaming_cfg
        logger.info(f"Streaming config: chunk_size={scfg.chunk_size}, shift_size={scfg.shift_size}")

        preprocessor_cfg = self.model.cfg.preprocessor
        hop_length_sec = preprocessor_cfg.get('window_stride', 0.01)
        self.hop_samples = int(hop_length_sec * self.sample_rate)

        self.shift_frames = scfg.shift_size[1] if isinstance(scfg.shift_size, list) else scfg.shift_size

        pre_cache = scfg.pre_encode_cache_size
        self.pre_encode_cache_size = pre_cache[1] if isinstance(pre_cache, list) else pre_cache

        self.drop_extra = scfg.drop_extra_pre_encoded

        self.final_padding_frames = (self.right_context + 1) * self.shift_frames
        padding_ms = self.final_padding_frames * hop_length_sec * 1000

        self.overlap_samples = self.pre_encode_cache_size * self.hop_samples
        overlap_ms = self.overlap_samples * 1000 / self.sample_rate

        shift_ms = self.shift_frames * hop_length_sec * 1000
        logger.info(f"Model loaded: {type(self.model).__name__} multilingual={self.multilingual}")
        logger.info(f"Shift size: {shift_ms:.0f}ms ({self.shift_frames} frames)")
        logger.info(f"Pre-encode cache: {self.pre_encode_cache_size} frames")
        logger.info(f"Final chunk padding: {padding_ms:.0f}ms ({self.final_padding_frames} frames)")
        logger.info(f"Audio overlap for resets: {overlap_ms:.0f}ms ({self.overlap_samples} samples)")

        self._warmup()

    def _warmup(self):
        """Run warmup inference using streaming API to claim GPU memory."""
        import time

        logger.info("Running warmup inference (streaming API) to claim GPU memory...")
        start = time.perf_counter()

        warmup_samples = self.sample_rate + (self.final_padding_frames * self.hop_samples)
        warmup_audio = np.zeros(warmup_samples, dtype=np.float32)

        with torch.inference_mode():
            if self.multilingual and hasattr(self.model, "set_inference_prompt"):
                self.model.set_inference_prompt(self.default_target_lang)

            audio_tensor = torch.from_numpy(warmup_audio).unsqueeze(0).cuda()
            audio_len = torch.tensor([len(warmup_audio)], device='cuda')

            mel, mel_len = self.model.preprocessor(input_signal=audio_tensor, length=audio_len)
            cache = self.model.encoder.get_initial_cache_state(batch_size=1)

            _ = self.model.conformer_stream_step(
                processed_signal=mel,
                processed_signal_length=mel_len,
                cache_last_channel=cache[0],
                cache_last_time=cache[1],
                cache_last_channel_len=cache[2],
                keep_all_outputs=True,
                previous_hypotheses=None,
                previous_pred_out=None,
                drop_extra_pre_encoded=0,
                return_transcription=True,
            )

        elapsed = (time.perf_counter() - start) * 1000
        logger.info(f"Warmup complete in {elapsed:.0f}ms - GPU memory claimed")

    def _init_session(self, session: ASRSession):
        """Initialize a fresh session."""
        cache = self.model.encoder.get_initial_cache_state(batch_size=1)
        session.cache_last_channel = cache[0]
        session.cache_last_time = cache[1]
        session.cache_last_channel_len = cache[2]

        if session.overlap_buffer is not None and len(session.overlap_buffer) > 0:
            session.accumulated_audio = session.overlap_buffer.copy()
            overlap_ms = len(session.overlap_buffer) * 1000 / self.sample_rate
            logger.debug(
                f"Session {session.id}: prepending {len(session.overlap_buffer)} samples "
                f"({overlap_ms:.0f}ms) of overlap audio"
            )
            session.overlap_buffer = None
        else:
            session.accumulated_audio = np.array([], dtype=np.float32)

        session.emitted_frames = 0
        session.previous_hypotheses = None
        session.pred_out_stream = None
        session.current_text = ""
        session.prompt_applied = False

    def _configure_session(self, session: ASRSession, target_lang: str):
        session.target_lang = target_lang
        session.prompt_applied = False

    async def websocket_handler(self, request: web.Request) -> web.WebSocketResponse:
        """Handle a WebSocket client connection."""
        import uuid

        ws = web.WebSocketResponse(max_msg_size=10 * 1024 * 1024)
        await ws.prepare(request)

        session_id = str(uuid.uuid4())[:8]
        try:
            default_lang = normalize_target_lang(self.default_target_lang)
        except ValueError:
            default_lang = "en-US"
        session = ASRSession(id=session_id, websocket=ws, target_lang=default_lang)
        self.sessions[session_id] = session

        logger.info(f"Client {session_id} connected (target_lang={default_lang})")

        try:
            async with self.inference_lock:
                await asyncio.get_event_loop().run_in_executor(
                    None, self._init_session, session
                )

            await ws.send_str(json.dumps({
                "type": "ready",
                "multilingual": self.multilingual,
                "default_target_lang": default_lang,
            }))
            logger.debug(f"Client {session_id}: sent ready")

            async for msg in ws:
                if msg.type == WSMsgType.BINARY:
                    await self._handle_audio(session, msg.data)
                elif msg.type == WSMsgType.TEXT:
                    try:
                        data = json.loads(msg.data)
                        msg_type = data.get("type")

                        if msg_type == "configure":
                            raw_lang = data.get("target_lang")
                            if raw_lang is not None:
                                try:
                                    lang = normalize_target_lang(str(raw_lang))
                                except ValueError as e:
                                    await ws.send_str(json.dumps({
                                        "type": "error",
                                        "message": str(e),
                                    }))
                                    continue
                                async with self.inference_lock:
                                    await asyncio.get_event_loop().run_in_executor(
                                        None, self._configure_session, session, lang
                                    )
                                logger.info(f"Client {session_id}: configured target_lang={lang}")
                                await ws.send_str(json.dumps({
                                    "type": "configured",
                                    "target_lang": lang,
                                }))
                        elif msg_type == "reset" or msg_type == "end":
                            finalize = data.get("finalize", True)
                            await self._reset_session(session, finalize=finalize)
                        else:
                            logger.warning(f"Client {session_id}: unknown message type: {msg_type}")

                    except json.JSONDecodeError:
                        logger.warning(f"Client {session_id}: invalid JSON")
                elif msg.type == WSMsgType.ERROR:
                    logger.error(f"Client {session_id} WebSocket error: {ws.exception()}")
                    break

            logger.info(f"Client {session_id} disconnected")

        except Exception as e:
            logger.error(f"Client {session_id} error: {e}")
            import traceback
            logger.error(traceback.format_exc())
            try:
                await ws.send_str(json.dumps({
                    "type": "error",
                    "message": str(e)
                }))
            except Exception:
                pass
        finally:
            if session_id in self.sessions:
                del self.sessions[session_id]

        return ws

    async def _handle_audio(self, session: ASRSession, audio_bytes: bytes):
        """Accumulate audio and process when enough frames available."""
        audio_np = np.frombuffer(audio_bytes, dtype=np.int16).astype(np.float32) / 32768.0

        if DEBUG_ASR:
            chunk_hash = hashlib.md5(audio_bytes).hexdigest()[:8]
            logger.debug(f"Session {session.id}: recv chunk {len(audio_bytes)}B hash={chunk_hash}")

        session.accumulated_audio = np.concatenate([session.accumulated_audio, audio_np])

        min_audio_for_chunk = (session.emitted_frames + self.shift_frames + 1) * self.hop_samples

        while len(session.accumulated_audio) >= min_audio_for_chunk:
            async with self.inference_lock:
                text = await asyncio.get_event_loop().run_in_executor(
                    None, self._process_chunk, session
                )

            if text is not None and text != session.current_text:
                session.current_text = text
                logger.debug(f"Session {session.id} interim: {text[-50:] if len(text) > 50 else text}")
                await session.websocket.send_str(json.dumps({
                    "type": "transcript",
                    "text": text,
                    "is_final": False,
                    "target_lang": session.target_lang,
                }))

            min_audio_for_chunk = (session.emitted_frames + self.shift_frames + 1) * self.hop_samples

    def _extract_hyp_text(self, hyp) -> Optional[str]:
        if not hyp:
            return None
        if hasattr(hyp, 'text'):
            return self._format_transcript(hyp.text)
        if isinstance(hyp, str):
            return self._format_transcript(hyp)
        return self._format_transcript(str(hyp))

    def _process_chunk(self, session: ASRSession) -> Optional[str]:
        """Process accumulated audio, extract new mel frames, run streaming inference."""
        try:
            self._apply_session_prompt(session)

            audio_tensor = torch.from_numpy(session.accumulated_audio).unsqueeze(0).cuda()
            audio_len = torch.tensor([len(session.accumulated_audio)], device='cuda')

            if DEBUG_ASR:
                audio_hash = _hash_audio(session.accumulated_audio)
                logger.debug(f"Session {session.id}: process audio={len(session.accumulated_audio)} hash={audio_hash}")

            with torch.inference_mode():
                mel, mel_len = self.model.preprocessor(
                    input_signal=audio_tensor,
                    length=audio_len
                )

                if DEBUG_ASR:
                    mel_hash = hashlib.md5(mel.cpu().numpy().tobytes()).hexdigest()[:8]
                    logger.debug(f"Session {session.id}: mel shape={mel.shape[-1]} hash={mel_hash}")

                available_frames = mel.shape[-1] - 1
                new_frame_count = available_frames - session.emitted_frames

                if new_frame_count < self.shift_frames:
                    return session.current_text

                if session.emitted_frames == 0:
                    chunk_start = 0
                    chunk_end = self.shift_frames
                    drop_extra = 0
                else:
                    chunk_start = session.emitted_frames - self.pre_encode_cache_size
                    chunk_end = session.emitted_frames + self.shift_frames
                    drop_extra = self.drop_extra

                chunk_mel = mel[:, :, chunk_start:chunk_end]
                chunk_len = torch.tensor([chunk_mel.shape[-1]], device='cuda')

                (
                    session.pred_out_stream,
                    transcribed_texts,
                    session.cache_last_channel,
                    session.cache_last_time,
                    session.cache_last_channel_len,
                    session.previous_hypotheses,
                ) = self.model.conformer_stream_step(
                    processed_signal=chunk_mel,
                    processed_signal_length=chunk_len,
                    cache_last_channel=session.cache_last_channel,
                    cache_last_time=session.cache_last_time,
                    cache_last_channel_len=session.cache_last_channel_len,
                    keep_all_outputs=False,
                    previous_hypotheses=session.previous_hypotheses,
                    previous_pred_out=session.pred_out_stream,
                    drop_extra_pre_encoded=drop_extra,
                    return_transcription=True,
                )

                session.emitted_frames += self.shift_frames

                if transcribed_texts and transcribed_texts[0]:
                    text = self._extract_hyp_text(transcribed_texts[0])
                    return text if text is not None else session.current_text

                return session.current_text

        except Exception as e:
            logger.error(f"Session {session.id} chunk processing error: {e}")
            import traceback
            logger.error(traceback.format_exc())
            return None

    async def _reset_session(self, session: ASRSession, finalize: bool = True):
        """Handle reset with soft or hard finalization."""
        import time

        audio_samples = len(session.accumulated_audio) if session.accumulated_audio is not None else 0
        audio_duration_ms = (audio_samples * 1000) // self.sample_rate
        logger.debug(
            f"Session {session.id} {'hard' if finalize else 'soft'} reset: "
            f"accumulated={audio_samples} samples ({audio_duration_ms}ms), "
            f"emitted={session.emitted_frames} frames"
        )

        if not finalize:
            text = session.current_text

            await session.websocket.send_str(json.dumps({
                "type": "transcript",
                "text": text,
                "is_final": True,
                "finalize": False,
                "target_lang": session.target_lang,
            }))

            logger.debug(f"Session {session.id} soft reset: '{text[-50:] if len(text) > 50 else text}'")
            return

        original_audio_length = len(session.accumulated_audio) if session.accumulated_audio is not None else 0

        if original_audio_length > 0:
            padding_samples = self.final_padding_frames * self.hop_samples
            silence_padding = np.zeros(padding_samples, dtype=np.float32)
            session.accumulated_audio = np.concatenate([session.accumulated_audio, silence_padding])

        final_text = session.current_text
        if session.accumulated_audio is not None and len(session.accumulated_audio) > 0:
            start_time = time.perf_counter()
            async with self.inference_lock:
                text = await asyncio.get_event_loop().run_in_executor(
                    None, self._process_final_chunk, session
                )
                if text is not None:
                    final_text = text
                    session.current_text = text
            elapsed_ms = (time.perf_counter() - start_time) * 1000
            logger.debug(
                f"Session {session.id} final chunk processed in {elapsed_ms:.1f}ms: "
                f"'{final_text[-50:] if len(final_text) > 50 else final_text}'"
            )

        if final_text.startswith(session.last_emitted_text):
            delta_text = final_text[len(session.last_emitted_text):].lstrip()
        else:
            delta_text = final_text
            logger.debug(
                f"Session {session.id}: ASR correction detected, "
                f"last='{session.last_emitted_text[-30:]}', new='{final_text[-30:]}'"
            )

        session.last_emitted_text = final_text

        await session.websocket.send_str(json.dumps({
            "type": "transcript",
            "text": delta_text,
            "is_final": True,
            "finalize": True,
            "target_lang": session.target_lang,
        }))

        logger.debug(
            f"Session {session.id} hard reset: delta='{delta_text}' "
            f"(cumulative='{final_text[-50:] if len(final_text) > 50 else final_text}')"
        )

        session.last_emitted_text = ""
        session.overlap_buffer = None
        self._init_session(session)

        logger.debug(
            f"Session {session.id} hard reset complete, state fully reset for next turn"
        )

    def _process_final_chunk(self, session: ASRSession) -> Optional[str]:
        """Process all remaining audio with keep_all_outputs=True."""
        try:
            if len(session.accumulated_audio) == 0:
                return session.current_text

            self._apply_session_prompt(session)

            audio_tensor = torch.from_numpy(session.accumulated_audio).unsqueeze(0).cuda()
            audio_len = torch.tensor([len(session.accumulated_audio)], device='cuda')

            with torch.inference_mode():
                mel, mel_len = self.model.preprocessor(
                    input_signal=audio_tensor,
                    length=audio_len
                )

                total_mel_frames = mel.shape[-1]
                remaining_frames = total_mel_frames - session.emitted_frames

                logger.debug(
                    f"Session {session.id} final chunk: "
                    f"total_mel={total_mel_frames}, emitted={session.emitted_frames}, "
                    f"remaining={remaining_frames}"
                )

                if remaining_frames <= 0:
                    logger.warning(f"Session {session.id}: No remaining frames to process!")
                    return session.current_text

                if session.emitted_frames == 0:
                    chunk_start = 0
                    drop_extra = 0
                else:
                    chunk_start = session.emitted_frames - self.pre_encode_cache_size
                    drop_extra = self.drop_extra

                chunk_mel = mel[:, :, chunk_start:]
                chunk_len = torch.tensor([chunk_mel.shape[-1]], device='cuda')

                (
                    session.pred_out_stream,
                    transcribed_texts,
                    session.cache_last_channel,
                    session.cache_last_time,
                    session.cache_last_channel_len,
                    session.previous_hypotheses,
                ) = self.model.conformer_stream_step(
                    processed_signal=chunk_mel,
                    processed_signal_length=chunk_len,
                    cache_last_channel=session.cache_last_channel,
                    cache_last_time=session.cache_last_time,
                    cache_last_channel_len=session.cache_last_channel_len,
                    keep_all_outputs=True,
                    previous_hypotheses=session.previous_hypotheses,
                    previous_pred_out=session.pred_out_stream,
                    drop_extra_pre_encoded=drop_extra,
                    return_transcription=True,
                )

                if transcribed_texts and transcribed_texts[0]:
                    final_text = self._extract_hyp_text(transcribed_texts[0])
                    if final_text is None:
                        return session.current_text
                    logger.debug(
                        f"Session {session.id} final chunk output: "
                        f"'{final_text[-50:] if len(final_text) > 50 else final_text}' "
                        f"(was: '{session.current_text[-30:] if len(session.current_text) > 30 else session.current_text}')"
                    )
                    return final_text

                logger.debug(f"Session {session.id} final chunk: no new text from model")
                return session.current_text

        except Exception as e:
            logger.error(f"Session {session.id} final chunk error: {e}")
            import traceback
            logger.error(traceback.format_exc())
            return None

    async def health_handler(self, request: web.Request) -> web.Response:
        """Health check endpoint."""
        return web.json_response({
            "status": "healthy" if self.model_loaded else "loading",
            "model_loaded": self.model_loaded,
            "model": self.model_name_or_path,
            "multilingual": self.multilingual,
            "default_target_lang": self.default_target_lang,
            "strip_lang_tags": self.strip_lang_tags,
            "att_context_size": [self.left_context, self.right_context],
        })

    async def start(self):
        """Start the HTTP + WebSocket server."""
        self.load_model()
        self.model_loaded = True

        logger.info(f"Starting streaming ASR server on ws://{self.host}:{self.port}")

        app = web.Application()
        app.router.add_get("/health", self.health_handler)
        app.router.add_get("/", self.websocket_handler)

        runner = web.AppRunner(app)
        await runner.setup()
        site = web.TCPSite(runner, self.host, self.port)
        await site.start()

        logger.info(f"ASR server listening on ws://{self.host}:{self.port}")
        logger.info(f"Health check available at http://{self.host}:{self.port}/health")
        await asyncio.Future()


def _env_bool(name: str, default: bool) -> bool:
    raw = os.environ.get(name)
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


def main():
    parser = argparse.ArgumentParser(description="Nemotron Streaming ASR WebSocket Server")
    parser.add_argument("--host", default=os.environ.get("NVIDIA_ASR_HOST", "0.0.0.0"), help="Host to bind to")
    parser.add_argument("--port", type=int, default=int(os.environ.get("NVIDIA_ASR_PORT", "8080")), help="Port to bind to")
    parser.add_argument(
        "--model",
        default=os.environ.get("NVIDIA_ASR_MODEL", DEFAULT_MODEL),
        help="HuggingFace model name or path to local .nemo file",
    )
    parser.add_argument(
        "--right-context",
        type=int,
        default=int(os.environ.get("NVIDIA_ASR_RIGHT_CONTEXT", "1")),
        choices=[0, 1, 3, 6, 13],
        help="Right context frames: 0=80ms, 1=160ms, 3=320ms, 6=560ms, 13=1.12s latency",
    )
    parser.add_argument(
        "--target-lang",
        default=os.environ.get("NVIDIA_ASR_LANG", "en-US"),
        help="Default target language locale (e.g. en-US) or auto",
    )
    parser.add_argument(
        "--strip-lang-tags",
        action=argparse.BooleanOptionalAction,
        default=_env_bool("NVIDIA_ASR_STRIP_LANG_TAGS", True),
        help="Strip detected language tags from transcript text",
    )
    args = parser.parse_args()

    if not torch.cuda.is_available():
        raise SystemExit(
            "CUDA GPU required for Nemotron ASR (Hermes Voice plugin). "
            "No CPU inference fallback is available."
        )

    try:
        default_lang = normalize_target_lang(args.target_lang)
    except ValueError as e:
        raise SystemExit(str(e)) from e

    server = ASRServer(
        model=args.model,
        host=args.host,
        port=args.port,
        right_context=args.right_context,
        default_target_lang=default_lang,
        strip_lang_tags=args.strip_lang_tags,
    )

    asyncio.run(server.start())


if __name__ == "__main__":
    main()
