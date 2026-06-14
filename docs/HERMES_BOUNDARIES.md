# Hermes config boundaries (read before install)

Lisa **integrates with** [Hermes Agent](https://github.com/NousResearch/hermes-agent) and [Hermes Workspace](https://github.com/outsourc-e/hermes-workspace). It does **not** replace them. This document explains what Lisa touches and what stays yours.

## What Lisa installer writes

| Location | Purpose | Lisa changes |
|----------|---------|--------------|
| `~/hermes-workspace/.env` | Workspace URL, API token, password, bootstrap model | **Yes** — pairing + `LISA_BOOTSTRAP_*` |
| `~/.hermes/config.yaml` | Gateway providers | **Yes** — adds `custom_providers.ollama` when missing |
| `nemoclaw/lisa-chat-model.env` (this repo) | Installed Ollama model tag | **Yes** — created by `setup-ollama-model.sh` |
| `nemoclaw/hermes-voice.env` (this repo) | Voice stack ports/paths | **Yes** — from `.example` |
| Hermes Workspace source | UI hooks, bootstrap routes | **Yes** — patches via `integrate-workspace-voice.sh` + `pnpm build` |

## What Lisa does **not** own

| Location | Notes |
|----------|--------|
| `~/.hermes/profiles/*` | Your Hermes agent profiles — Lisa reads Ollama tags only; does not overwrite cloud keys unless you run a full clear |
| Hermes dashboard settings | Optional; Lisa does not require dashboard for chat |
| Workspace git history | Patches are file copies + small TS edits — review with `git diff` in your workspace clone |
| Cloud LLM API keys | Lisa installer targets **local Ollama under 20B**; cloud-only gateway config is not the default path |

## Warnings

1. **Re-running install** with `--integrate` re-applies Workspace patches and rebuilds. Back up custom edits to patched files (`chat-composer.tsx`, `sessions.ts`, bootstrap routes) if you modified them by hand.

2. **`clear-for-fresh-install.sh`** stops services and wipes Lisa install state. With `--wipe-chats` it resets agent session data. Use `--keep-hermes-profiles` if you want to keep `~/.hermes/profiles/*`.

3. **`~/.hermes/config.yaml`** is shared with any other Hermes tooling on the same machine. Lisa adds Ollama gateway wiring; it does not delete unrelated provider blocks.

4. **Workspace password** (`HERMES_PASSWORD` in `~/hermes-workspace/.env`) is generated at install — store it safely. Lisa voice reads it for server-side auth; never commit `.env` files.

5. **LAN / HTTPS** — Lisa can install nginx on `:13080` / WSS `:8088` for phone microphone access. Requires `sudo` once; uses a self-signed cert in `/etc/hermes-voice/ssl/`.

6. **Hermes upstream updates** — After `git pull` in `hermes-workspace`, run:
   ```bash
   ./scripts/integrate-workspace-voice.sh ~/hermes-workspace
   cd ~/hermes-workspace && pnpm build
   ```

## Verify without guessing

```bash
./scripts/verify-lisa-stack.sh
```

See [INSTALL.md](INSTALL.md) for the full install contract and [USER_GUIDE.md](USER_GUIDE.md) for UI screenshots.
