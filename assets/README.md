# Hermes Voice assets

Vendored GPU model caches. Not committed to git.

## Required models

| Model | Path under `assets/` |
|-------|----------------------|
| Nemotron ASR 0.6B | `hf_cache/hub/models--nvidia--nemotron-3.5-asr-streaming-0.6b/` |
| Coqui XTTS v2 | `xtts_tts_data/tts_models--multilingual--multi-dataset--xtts_v2/model.pth` |

## Validate

```bash
./scripts/install-voice-assets.sh
```

Or as part of full install:

```bash
./scripts/install.sh
```

See [docs/INSTALL.md](../docs/INSTALL.md) for download instructions if ASR is missing.
