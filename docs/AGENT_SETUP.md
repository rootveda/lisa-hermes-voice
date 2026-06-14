# Agent setup guide (LLM / coding agents)

This document is for **automated coding agents** (Cursor, Copilot, Claude Code, CI bots, etc.) that must install, verify, or repair **Lisa — Hermes Voice** on a Linux machine with an NVIDIA GPU.

Humans should start with [INSTALL.md](INSTALL.md) and [USER_GUIDE.md](USER_GUIDE.md). Agents should follow this file first.

**Repository:** https://github.com/rootveda/lisa-hermes-voice  
**Standalone full Lisa (different product):** https://github.com/rootveda/lisa-realtime-voice-assistant

---

## 1. Variables (use these — never hardcode user paths)

| Symbol | Meaning | Default |
|--------|---------|---------|
| `REPO_ROOT` | This git clone | Directory containing `scripts/install.sh` |
| `WORKSPACE_DIR` | Hermes Workspace checkout | `~/hermes-workspace` |
| `GW_PORT` | Hermes API gateway | `8642` |
| `WS_PORT` | Hermes Workspace HTTP | `13000` |
| `VOICE_WS_PORT` | Lisa voice WebSocket | `7861` |
| `LAN_HTTPS_PORT` | nginx HTTPS proxy (phone mic) | `13080` |

Set once per session:

```bash
export REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
export WORKSPACE_DIR="${HERMES_WORKSPACE_DIR:-${HOME}/hermes-workspace}"
cd "${REPO_ROOT}"
```

**Do not** write `/home/<user>/Documents/...` or machine-specific backup paths into docs, commits, or logs you publish.

---

## 2. Preconditions (run before install)

Execute in order. **Stop** if a hard requirement fails.

```bash
cd "${REPO_ROOT}"

# GPU (required)
nvidia-smi >/dev/null 2>&1 || { echo "STOP: NVIDIA GPU + driver required"; exit 1; }

# Docker with GPU (required for ASR + XTTS)
docker info >/dev/null 2>&1 || { echo "STOP: Docker required"; exit 1; }
docker run --rm --gpus all nvidia/cuda:12.0.0-base-ubuntu22.04 nvidia-smi >/dev/null 2>&1 \
  || { echo "STOP: NVIDIA Container Toolkit required"; exit 1; }

# Node 22+ (Workspace build)
node -v 2>/dev/null | grep -qE '^v(2[2-9]|[3-9][0-9])' \
  || { echo "STOP: Node.js 22+ required"; exit 1; }

# Python 3.12 (installer creates .venv)
python3.12 --version >/dev/null 2>&1 || python3 --version
```

| Requirement | Minimum |
|-------------|---------|
| OS | Linux x86_64 |
| GPU VRAM | ~12 GB shared (LLM + ASR + TTS) |
| Disk | ~5 GB voice models + Ollama model |
| Network | Internet for first-time model pulls |

**Not supported:** macOS-only, CPU-only, cloud-only LLM (no Ollama).

---

## 3. Choose a workflow

```
                    ┌─────────────────┐
                    │  Preconditions  │
                    │      pass?      │
                    └────────┬────────┘
                             │ yes
              ┌──────────────┼──────────────┐
              ▼              ▼              ▼
        Fresh machine   Stack broken    Stack running
              │              │              │
              ▼              ▼              ▼
         Workflow A     Workflow D     Workflow C
         (or B auto)     (repair)       (verify only)
```

| Workflow | When | Section |
|----------|------|---------|
| **A** | First install, interactive OK | §4 |
| **B** | CI / agent, no prompts | §5 |
| **C** | Stack may already run | §6 |
| **D** | Chat/voice/gateway broken | §7 |
| **E** | Phone mic on LAN | §8 |

Read [HERMES_BOUNDARIES.md](HERMES_BOUNDARIES.md) before modifying `~/.hermes` or `WORKSPACE_DIR`.

---

## 4. Workflow A — Fresh install (interactive)

```bash
cd "${REPO_ROOT}"
chmod +x scripts/*.sh scripts/lib/*.sh network/scripts/*.sh 2>/dev/null || true

# Optional: full reset (stops stack, clears checkpoint; --wipe-chats removes chat history)
./scripts/clear-for-fresh-install.sh --wipe-chats

# Guided 9-step wizard
./scripts/install.sh --workspace "${WORKSPACE_DIR}"
```

Installer steps (for agent context):

| Step | Script area | Outcome |
|------|-------------|---------|
| 1 | GPU / Docker / Node | Abort if missing |
| 2 | `setup_environment.sh` | `.venv` |
| 3 | `install-hermes-agent.sh` | Gateway on `:8642` |
| 4 | Workspace clone/build | UI on `:13000` |
| 5 | Voice Docker images | Nemotron + XTTS |
| 6 | `setup-ollama-model.sh` | `nemoclaw/lisa-chat-model.env` |
| 7 | `integrate-workspace-voice.sh` | Lisa button in composer |
| 8 | `start-lisa-stack.sh` | All services up |
| 9 | `bootstrap-workspace-ready.sh` + verify | Session `main` ready |

---

## 5. Workflow B — Non-interactive (agents / CI)

Use when the human is not available to answer prompts.

```bash
cd "${REPO_ROOT}"
chmod +x scripts/*.sh

./scripts/clear-for-fresh-install.sh --wipe-chats   # skip if intentional upgrade
./scripts/install.sh \
  --yes-all \
  --integrate \
  --lan \
  --workspace "${WORKSPACE_DIR}"
```

`--yes-all` implies: download voice models, pull Ollama, integrate, start stack, bootstrap `main`, run `scripts/test-stack-e2e.py`.

**Resume** after partial install:

```bash
./scripts/install.sh --resume --workspace "${WORKSPACE_DIR}"
# or
./scripts/install.sh --from-step 6 --workspace "${WORKSPACE_DIR}"
```

Checkpoint file: `nemoclaw/.lisa-install.state` (gitignored — never commit).

---

## 6. Workflow C — Verify only (success contract)

**Primary success signal:** `verify-lisa-stack.sh` exits `0`.

```bash
cd "${REPO_ROOT}"
export HERMES_WORKSPACE_DIR="${WORKSPACE_DIR}"

./scripts/verify-lisa-stack.sh          # full (includes chat probe)
./scripts/verify-lisa-stack.sh --quick  # skip slow LLM inference
```

Checks include:

- `nemoclaw/lisa-chat-model.env` exists (`LISA_CHAT_MODEL`)
- `WORKSPACE_DIR/.env` has `HERMES_API_TOKEN`, `LISA_BOOTSTRAP_READY=1`
- `~/.hermes/config.yaml` has Ollama gateway wiring
- Ollama model on disk
- Gateway chat probe (unless `--quick`)
- Voice bridge on `:7861`

**Full E2E** (stack must be running):

```bash
cd "${REPO_ROOT}"
source .venv/bin/activate
python scripts/test-stack-e2e.py
```

E2E covers: login → chat on `main` → **new UUID session** → Lisa voice WebSocket auth.

**Human UI check:** open `http://127.0.0.1:13000/chat/main` → send one message → click **Lisa** (green = listening). Screenshots: [USER_GUIDE.md](USER_GUIDE.md).

---

## 7. Workflow D — Repair broken stack

Symptom → action (run from `REPO_ROOT`):

| Symptom | Command |
|---------|---------|
| Gateway down / chat 500 | `./scripts/repair-lisa-stack.sh` |
| Ollama not wired to gateway | `./scripts/configure-hermes-ollama-gateway.sh` |
| Session `main` missing model | `./scripts/bootstrap-workspace-ready.sh` |
| Lisa button missing | `./scripts/integrate-workspace-voice.sh "${WORKSPACE_DIR}"` then `cd "${WORKSPACE_DIR}" && pnpm build` |
| Everything wrong | `./scripts/clear-for-fresh-install.sh --wipe-chats` then Workflow A or B |

After any repair:

```bash
./scripts/verify-lisa-stack.sh
```

---

## 8. Workflow E — LAN / phone microphone (HTTPS)

Browsers **block mic** on `http://<LAN-IP>:13000`. Phones need HTTPS.

```bash
cd "${REPO_ROOT}"
sudo ./network/scripts/network-proxy.sh install "${REPO_ROOT}"
./network/scripts/network-proxy.sh print-urls
```

User opens: `https://<LAN-IP>:13080/chat/main` → accept self-signed cert → allow mic.

Details: [USER_GUIDE.md §12](USER_GUIDE.md#12-https-and-microphone-lan--phones).

---

## 9. Port map

| Service | Port | URL / endpoint |
|---------|------|----------------|
| Hermes Workspace | 13000 | `http://127.0.0.1:13000/chat/main` |
| Hermes gateway | 8642 | `http://127.0.0.1:8642/health` |
| Ollama | 11434 | `http://127.0.0.1:11434` |
| Lisa voice WS | 7861 | `ws://127.0.0.1:7861/ws/mobile-voice` |
| LAN HTTPS (Workspace) | 13080 | `https://<LAN-IP>:13080/chat/main` |
| LAN WSS (voice) | 8088 | `wss://<LAN-IP>:8088/ws/mobile-voice` |

Start / stop:

```bash
export HERMES_WORKSPACE_DIR="${WORKSPACE_DIR}"
./scripts/start-lisa-stack.sh
./scripts/stop-lisa-stack.sh
```

---

## 10. Key files (for agents editing code)

| Path | Role |
|------|------|
| `scripts/install.sh` | Main orchestrator |
| `scripts/verify-lisa-stack.sh` | Install contract |
| `scripts/voice_stack.sh` | ASR + XTTS + bridge |
| `scripts/bootstrap-workspace-ready.sh` | Seed session `main` |
| `scripts/patches/use-lisa-bootstrap-model.ts` | Workspace session default model |
| `app/pipecat_bots/hermes_workspace_patches.py` | Bootstrap API + patch helpers |
| `app/pipecat_bots/workspace_bridge_llm.py` | Voice → gateway LLM |
| `packages/hermes-voice-workspace/` | Lisa UI hook package |
| `nemoclaw/lisa-chat-model.env` | Installed Ollama tag (local, gitignored) |
| `nemoclaw/hermes-voice.env` | Voice ports (local, gitignored) |

Unit tests:

```bash
./scripts/setup_environment.sh
source .venv/bin/activate
pytest app/tests/ -q
./scripts/test/gpu-model-select.test.sh
./scripts/test/hermes-profile-read.test.sh
```

---

## 11. Agent rules for git / secrets

Before `git commit` or `git push`:

1. Run `./scripts/git-push-guard.sh` (or enable `.githooks/pre-push`).
2. **Never commit:** `nemoclaw/*.env`, `certs/`, `.venv/`, passwords, `HERMES_PASSWORD=...` literals, or absolute paths from the host machine (use `REPO_ROOT` / `WORKSPACE_DIR` in docs).
3. Use placeholders in docs: `REPO_ROOT`, `WORKSPACE_DIR`, `~/hermes-workspace`.
4. Do not track `backup_*` working copies — only the clean `lisa-hermes-voice` repo.

Enable hooks after clone:

```bash
git config core.hooksPath .githooks
chmod +x scripts/git-push-guard.sh .githooks/pre-push
```

---

## 12. Failure playbook (quick reference)

| `verify-lisa-stack` failure | Fix |
|-----------------------------|-----|
| Chat model env missing | Re-run install step 6 or `./scripts/setup-ollama-model.sh` |
| Workspace API token missing | `./scripts/repair-lisa-stack.sh` |
| Bootstrap not ready | `./scripts/bootstrap-workspace-ready.sh` |
| Gateway / Ollama probe fail | `./scripts/configure-hermes-ollama-gateway.sh` |
| Voice bridge down | `./scripts/voice_stack.sh` or `./scripts/start-lisa-stack.sh` |
| E2E new-session fail | Ensure `integrate` ran; check `scripts/patches/` applied in Workspace |
| GPU OOM | Smaller Ollama model: `gemma4:e2b-it-q4_K_M` |

---

## 13. Related documentation

| Doc | Use when |
|-----|----------|
| [INSTALL.md](INSTALL.md) | Human-oriented install, flags, troubleshooting |
| [USER_GUIDE.md](USER_GUIDE.md) | UI walkthrough, screenshots, HTTPS |
| [HERMES_BOUNDARIES.md](HERMES_BOUNDARIES.md) | What Lisa writes in Hermes config |
| [VOICE_PLUGIN.md](VOICE_PLUGIN.md) | Workspace hook integration |
| [README.md](../README.md) | Project overview, credits, topics |

---

## 14. Definition of done (agents)

Treat setup as **complete** only when all of the following are true:

1. `./scripts/verify-lisa-stack.sh` exits `0` (full, not `--quick`, after fresh install).
2. `python scripts/test-stack-e2e.py` exits `0` (with stack running).
3. Workspace URL loads; session `main` accepts a chat message.
4. Lisa voice WebSocket accepts connection after first chat message in session.
5. No secrets or local machine paths were added to the git tree.

Report to the user: Workspace URL, whether LAN HTTPS was configured, and that verification passed — **not** the `HERMES_PASSWORD` value.
