# Lisa — Hermes Voice

GPU voice stack for [Hermes Workspace](https://github.com/outsourc-e/hermes-workspace).  
The installer is a **one-shot wizard** — open the printed URL, session `main` is ready, click Lisa to talk.

ABHAY

## Know if install is complete

After install or any time you are unsure:

```bash
./scripts/verify-lisa-stack.sh
```

This checks the **install contract** explicitly (not just “port is open”):

| Check | Why it matters |
|-------|----------------|
| `nemoclaw/lisa-chat-model.env` | Workspace knows which Ollama model to use |
| `~/.hermes/config.yaml` → `custom_providers.ollama` | **Gateway can call Ollama** (chat was broken without this) |
| Ollama model pulled | Model exists on disk |
| Gateway chat probe | End-to-end LLM reply, not just `/health` |
| Workspace bootstrap | Session `main` ready |
| Voice bridge | Lisa mic path |

`--quick` skips the slow chat inference probe. Install step 9 always runs verification; `--yes-all` also runs full e2e.

**Visual guide:** [USER_GUIDE.md](USER_GUIDE.md) — screenshots, Lisa voice, **HTTPS/mic on LAN**.

### Lisa voice on phones (HTTPS required)

Browsers **block the microphone** on `http://<LAN-IP>:13000`. For Lisa on a phone, tablet, or another PC on Wi‑Fi:

```bash
sudo ./network/scripts/network-proxy.sh install "$(pwd)"
./network/scripts/network-proxy.sh print-urls
```

Open **`https://<LAN-IP>:13080/chat/main`**, accept the self-signed certificate, then allow the mic when Lisa starts.

Details: [USER_GUIDE.md §12 — HTTPS and microphone](USER_GUIDE.md#12-https-and-microphone-lan--phones).

**Hermes config boundaries:** [HERMES_BOUNDARIES.md](HERMES_BOUNDARIES.md) — what Lisa changes in `~/.hermes` and Workspace (read before install).

**Coding agents / LLM assistants:** [AGENT_SETUP.md](AGENT_SETUP.md) — structured workflows, verify contract, port map, git rules.

**Two commands (reset + install):** see [Fresh install](#fresh-install-always-two-commands).

---

## Fresh install (always two commands)

**1. Clear** — stop stack, remove install checkpoint, reset Hermes agent state:

```bash
cd "/path/to/Hermes Voice"
./scripts/clear-for-fresh-install.sh --wipe-chats
```

**2. Install** — interactive guided wizard:

```bash
./scripts/install.sh
```

Add `--keep-hermes-profiles` to step 1 if you want to keep `~/.hermes/profiles/*`.

**Automated install** (no y/n prompts, LAN + bootstrap + e2e):

```bash
./scripts/install.sh --yes-all --integrate --lan --workspace ~/hermes-workspace
```

`clear-for-fresh-install.sh` does **not** install. `install.sh` does **not** wipe `~/.hermes` unless you cleared first.

One-shot wrapper (both steps): `./scripts/reset-fresh-install.sh --lan --wipe-chats`

---

## What the installer does (9 steps)

| Step | Action |
|------|--------|
| 1 | Check NVIDIA GPU, Docker, Node 22+ |
| 2 | Python `.venv` for Lisa voice bridge |
| 3 | Install **hermes-agent** (API gateway only — no profile model writes) |
| 4 | Hermes Workspace + network (`--lan` binds `0.0.0.0`) |
| 5 | Lisa voice backend: Nemotron ASR + XTTS (~5 GB) |
| 6 | Install **Ollama** + pull local model under 20B (auto if missing) |
| 7 | Integrate Lisa UI hook + rebuild Workspace |
| 8 | Start gateway + Workspace + Lisa voice |
| 9 | Bootstrap session **`main`**, health checks, optional e2e gate |

---

## Requirements

| Requirement | Notes |
|-------------|--------|
| **Linux + NVIDIA GPU** | `nvidia-smi` (Lisa voice does not run on Mac/CPU-only) |
| **Docker** | GPU containers for ASR + XTTS |
| **Python 3.12** | Voice bridge (installer creates `.venv`) |
| **Node.js 22+** | Hermes Workspace build |
| **~12+ GB GPU VRAM** | LLM + ASR + TTS share the GPU |
| **Disk ~5 GB** | ASR + XTTS assets (+ Ollama model size) |

---

## One-shot install

Prefer the **two commands** in [Fresh install](#fresh-install-always-two-commands) above.

**Interactive only** (after clear):

```bash
chmod +x scripts/install.sh
./scripts/install.sh --workspace ~/hermes-workspace
```

**Fully automated** (after clear):

```bash
./scripts/install.sh --yes-all --integrate --lan --workspace ~/hermes-workspace
```

`--yes-all` means **no y/n** — do not use it if you want the guided wizard.

At the end you get:

- **One bookmark URL** (LAN IP when `--lan`, path `/chat/main`)
- Login password (from Workspace `.env`)
- **Chat ready on session main** — model already selected — click **Lisa** to talk

`--yes-all` defaults to **LAN** access and runs the stack e2e test before exiting.

---

## Full reset (broken install or zombie gateway)

```bash
./scripts/clear-for-fresh-install.sh --wipe-chats
./scripts/install.sh --lan --integrate
```

Or combined: `./scripts/reset-fresh-install.sh --lan --wipe-chats`

| Flag (clear step) | Purpose |
|-------------------|---------|
| `--keep-hermes-profiles` | Wipe agent only; keep `~/.hermes/profiles/*` |
| `--wipe-chats` | Delete `~/hermes-workspace/.runtime/` (old chat history) |

| Flag (install step) | Purpose |
|---------------------|---------|
| `--lan` / `--local` | Network bind mode |
| `--yes-all` | No prompts + e2e gate |

Chat history lives in **`~/hermes-workspace/.runtime/local-sessions.json`**. Clear without `--wipe-chats` keeps old chats.

---

## Ollama model (required, under 20B)

Lisa uses **local Ollama only** — no cloud API keys or Anthropic/OpenAI setup. The installer:

1. Checks for an installed Ollama model under 20B (or a Hermes config pointing at one on disk)
2. If none found, tells you and installs Ollama + pulls a GPU-sized model

| Available VRAM (after ~6 GB voice headroom) | Model |
|---------------------------------------------|-------|
| ≥ ~7 GB free | `gemma4:e2b-gpu-32k` |
| Tighter | `gemma4:e2b-it-q4_K_M` |

Lisa never writes cloud provider keys or `model:` into Hermes profile YAML.

---

## Start / stop / repair

```bash
export HERMES_WORKSPACE_DIR=~/hermes-workspace
./scripts/start-lisa-stack.sh       # gateway + Workspace + voice
./scripts/stop-lisa-stack.sh        # stop all Lisa/Hermes processes
./scripts/repair-lisa-stack.sh        # token sync + Ollama gateway + restart + health
./scripts/verify-lisa-stack.sh        # explicit install contract checklist
./scripts/bootstrap-workspace-ready.sh  # re-seed session main after manual start
```

Voice WebSocket: `ws://127.0.0.1:7861/ws/mobile-voice`

---

## Tests

```bash
./scripts/test/gpu-model-select.test.sh
./scripts/test/hermes-profile-read.test.sh
./scripts/test-install-smoke.sh      # health + full stack e2e (stack must be running)
```

Install with `--yes-all` runs `test-stack-e2e.py` automatically at step 9.

---

## Hermes config boundaries (what Lisa writes)

| Location | Lisa may write |
|----------|----------------|
| Profile `.env` | `API_SERVER_ENABLED=true`, `API_SERVER_KEY` |
| `~/.hermes/.env` | Same API key sync |
| Workspace `.env` | `HERMES_API_*`, `HERMES_PASSWORD`, `HOST`, `COOKIE_SECURE`, **`LISA_BOOTSTRAP_*`** |

Lisa **never** configures cloud LLM providers. It only sets gateway tokens and Lisa-owned Workspace keys (`LISA_BOOTSTRAP_*`).

---

## Non-interactive flags

| Flag | Purpose |
|------|---------|
| `--yes-all` | Auto-download models, pull Ollama, integrate, start, bootstrap, e2e; default LAN |
| `--lan` / `--access lan` | Bind Workspace on `0.0.0.0` + show LAN IP |
| `--yes-download-models` | Skip voice model prompts |
| `--yes-ollama` | Pull recommended Ollama model |
| `--yes-start-stack` | Start services at end |
| `--resume` / `--from-step N` | Resume from checkpoint (`nemoclaw/.lisa-install.state`) |
| `--reset-state` | Clear install checkpoint |
| `--workspace PATH` | Existing Hermes checkout |

---

## Models

| Role | Model | Size |
|------|--------|------|
| STT | `nvidia/nemotron-3.5-asr-streaming-0.6b` | ~2.3 GB |
| TTS | Coqui XTTS v2 | ~1.8 GB |
| LLM | Ollama under 20B or Hermes profile model | ~7 GB typical |

---

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| Install stopped at Hermes | `./scripts/clear-for-fresh-install.sh` then `./scripts/install.sh` |
| **Mic blocked on phone / LAN** | Use `https://<LAN-IP>:13080/chat/main` — not `http://…:13000`. See [USER_GUIDE §12](USER_GUIDE.md#12-https-and-microphone-lan--phones) |
| **No mic prompt on mobile** | Accept self-signed cert at `:13080` first, then click Lisa |
| LAN HTTPS not reachable | `sudo ./network/scripts/network-proxy.sh install "$(pwd)"` or `./scripts/repair-lisa-stack.sh` |
| Gateway not up | `./scripts/repair-lisa-stack.sh` |
| Lisa button missing | Re-run with `--integrate`, or `pnpm build` in Workspace |
| No LLM reply / chat 500 | Gateway not wired to Ollama — run `./scripts/configure-hermes-ollama-gateway.sh` or `./scripts/repair-lisa-stack.sh` |
| No LLM reply | Check `nemoclaw/lisa-chat-model.env`; re-run step 6 |
| Old chats after “fresh” install | Use `reset-fresh-install.sh --wipe-chats` |
| No LAN IP in output | Use `--lan` or `--yes-all` (defaults to LAN) |
| OOM on GPU | Smaller model: `ollama pull gemma4:e2b-gpu-32k` |

---

## Ports

| Service | Port |
|---------|------|
| Hermes Workspace | 13000 |
| Hermes gateway | 8642 |
| Ollama | 11434 |
| Lisa voice WebSocket | 7861 |
| **LAN Workspace HTTPS** (mic on phones) | **13080** → proxies :13000 |
| **LAN voice WSS** (mic on phones) | **8088** → proxies :7861 |
| Nemotron ASR | 8080 |
| XTTS | 80 |
