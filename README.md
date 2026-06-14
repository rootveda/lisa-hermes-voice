# Lisa — Hermes Voice

[![GPU](https://img.shields.io/badge/GPU-NVIDIA-green.svg)](docs/INSTALL.md)
[![Hermes](https://img.shields.io/badge/Hermes-Workspace-orange.svg)](https://github.com/outsourc-e/hermes-workspace)

```
    ██╗     ██╗███████╗ █████╗     ███████╗ ██████╗ ██████╗     ██╗  ██╗███████╗██████╗ ███╗   ███╗███████╗███████╗
    ██║     ██║██╔════╝██╔══██╗    ██╔════╝██╔═══██╗██╔══██╗    ██║  ██║██╔════╝██╔══██╗████╗ ████║██╔════╝██╔════╝
    ██║     ██║███████╗███████║    █████╗  ██║   ██║██████╔╝    ███████║█████╗  ██████╔╝██╔████╔██║█████╗  ███████╗
    ██║     ██║╚════██║██╔══██║    ██╔══╝  ██║   ██║██╔══██╗    ██╔══██║██╔══╝  ██╔══██╗██║╚██╔╝██║██╔══╝  ╚════██║
    ███████╗██║███████║██║  ██║    ██║     ╚██████╔╝██║  ██║    ██║  ██║███████╗██║  ██║██║ ╚═╝ ██║███████╗███████║
    ╚══════╝╚═╝╚══════╝╚═╝  ╚═╝    ╚═╝      ╚═════╝ ╚═╝  ╚═╝    ╚═╝  ╚═╝╚══════╝╚═╝  ╚═╝╚═╝     ╚═╝╚══════╝╚══════╝

              Lisa for Hermes  ·  GPU voice (ASR + TTS + chat bridge)  ·  ABHAY
```

**One-shot GPU voice installer for [Hermes Workspace](https://github.com/outsourc-e/hermes-workspace).**  
Local stack: **Nemotron ASR** + **Coqui XTTS** + WebSocket bridge. LLM = **the Ollama model you pick in Workspace chat** (under 20B).

> **Hermes Workspace is installed separately** (or by this installer). This repo is the Lisa voice layer + guided install — not a fork of Hermes.

**Keywords:** `hermes-agent`, `hermes-workspace`, `ollama`, `voice-assistant`, `nemotron`, `xtts`, `pipecat`, `local-llm`, `gpu`, `nvidia`, `websocket`, `lan-https`, `offline-voice`

---

## Screenshots

| Login | Main chat | Model (Ollama) |
|-------|-----------|----------------|
| ![login](docs/screenshots/00-login-password.png) | ![main](docs/screenshots/01-main-after-login.png) | ![model](docs/screenshots/02-model-selector.png) |

| New session | Lisa needs 1st message | Lisa active (green) |
|-------------|------------------------|---------------------|
| ![new](docs/screenshots/04-new-chat-before-message.png) | ![toast](docs/screenshots/05-lisa-needs-first-message.png) | ![active](docs/screenshots/07-lisa-active-listening.png) |

Full walkthrough + **usage examples**: **[docs/USER_GUIDE.md](docs/USER_GUIDE.md)** (sidebar, sample prompts, HTTPS/mic on phones).

---

## Quick start

```bash
git clone https://github.com/rootveda/lisa-hermes-voice.git
cd lisa-hermes-voice
chmod +x scripts/install.sh
./scripts/install.sh
```

Verify anytime:

```bash
./scripts/verify-lisa-stack.sh
```

Open **`http://127.0.0.1:13000/chat/main`** → send a message → click **Lisa** for voice.

---

## Two commands (fresh machine)

```bash
./scripts/clear-for-fresh-install.sh --wipe-chats   # optional reset
./scripts/install.sh                               # guided wizard
```

Automated (LAN + integrate + bootstrap):

```bash
./scripts/install.sh --yes-all --integrate --lan --workspace ~/hermes-workspace
```

Details: **[docs/INSTALL.md](docs/INSTALL.md)**

---

## What you get

| Component | Role |
|-----------|------|
| `scripts/install.sh` | 9-step wizard: GPU check → Hermes → Workspace → Ollama → Lisa hook → start |
| `scripts/voice_stack.sh` | Nemotron ASR + XTTS + voice bridge `:7861` |
| `packages/hermes-voice-workspace/` | **Lisa** button in Workspace composer |
| `scripts/verify-lisa-stack.sh` | Pass/fail install contract (gateway ↔ Ollama, voice auth) |
| `network/scripts/network-proxy.sh` | Optional LAN **HTTPS** `:13080` + **WSS** `:8088` (phone mic) |

**Ports:** Workspace `13000` · Gateway `8642` · Voice WS `7861` · LAN HTTPS `13080` · LAN WSS `8088`

---

## Phone / LAN microphone (HTTPS)

Browsers **block the mic** on `http://192.168.x.x:13000`. For phones on Wi‑Fi:

```bash
sudo ./network/scripts/network-proxy.sh install "$(pwd)"
# open https://<LAN-IP>:13080/chat/main — accept self-signed cert once
```

See **[USER_GUIDE §12](docs/USER_GUIDE.md#12-https-and-microphone-lan--phones)**.

---

## Hermes config warning

Lisa writes **`~/hermes-workspace/.env`**, **`~/.hermes/config.yaml`** (Ollama provider), and **patches** your Workspace checkout. It does **not** replace Hermes upstream.

Read before install: **[docs/HERMES_BOUNDARIES.md](docs/HERMES_BOUNDARIES.md)**

---

## Full Lisa (standalone product)

This repo is **Lisa for Hermes** — voice hook + installer only.

For the **full Lisa realtime assistant** (standalone stack, RAG, vision, Nemotron + Gemma + XTTS):

**[github.com/rootveda/lisa-realtime-voice-assistant](https://github.com/rootveda/lisa-realtime-voice-assistant)**

---

## Docs

| Doc | Content |
|-----|---------|
| [AGENT_SETUP.md](docs/AGENT_SETUP.md) | **LLM / coding agent** setup (workflows, verify contract, git rules) |
| [INSTALL.md](docs/INSTALL.md) | Requirements, flags, troubleshooting |
| [USER_GUIDE.md](docs/USER_GUIDE.md) | Screenshots, **usage examples**, Lisa on/off, HTTPS |
| [HERMES_BOUNDARIES.md](docs/HERMES_BOUNDARIES.md) | What Lisa changes in Hermes config |
| [VOICE_PLUGIN.md](docs/VOICE_PLUGIN.md) | Hook integration details |

---

## Tests

```bash
./scripts/setup_environment.sh
source .venv/bin/activate
pytest app/tests/ -q
./scripts/test-install-smoke.sh
# with stack running:
python scripts/test-stack-e2e.py
```

---

## Credits

Lisa — Hermes Voice builds on these projects (thank you to all maintainers):

| Layer | Project |
|-------|---------|
| Agent / gateway | [Hermes Agent](https://github.com/NousResearch/hermes-agent) (Nous Research) |
| Workspace UI | [Hermes Workspace](https://github.com/outsourc-e/hermes-workspace) |
| Local LLM | [Ollama](https://ollama.com) |
| Speech-to-text | [NVIDIA Nemotron ASR](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) |
| Text-to-speech | [Coqui XTTS v2](https://github.com/coqui-ai/TTS) |
| Voice pipeline | [Pipecat](https://github.com/pipecat-ai/pipecat) |
| Reverse proxy | [nginx](https://nginx.org) |
| Containers | [Docker](https://www.docker.com) · [NVIDIA Container Toolkit](https://github.com/NVIDIA/nvidia-container-toolkit) |

Standalone Lisa lineage: [lisa-realtime-voice-assistant](https://github.com/rootveda/lisa-realtime-voice-assistant).

---

## Push guard (contributors)

```bash
chmod +x scripts/git-push-guard.sh .githooks/pre-push
git config core.hooksPath .githooks
./scripts/git-push-guard.sh
```

Blocks commits containing local paths, `.env` secrets, certs, or model caches.
