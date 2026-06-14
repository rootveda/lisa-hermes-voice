# Lisa — Workspace user guide

Visual walkthrough for using **Lisa voice** inside **Hermes Workspace** after install.

ABHAY

| Doc | Purpose |
|-----|---------|
| [INSTALL.md](INSTALL.md) | Install, clear, repair, verify |
| **This guide** | Screenshots, **usage examples**, clicks for chat & Lisa voice |
| [VOICE_PLUGIN.md](VOICE_PLUGIN.md) | Hook integration details |

---

## Installer banner (terminal)

When you run `./scripts/install.sh`, you should see this ASCII banner:

```
    ██╗     ██╗███████╗ █████╗     ███████╗ ██████╗ ██████╗     ██╗  ██╗███████╗██████╗ ███╗   ███╗███████╗███████╗
    ██║     ██║██╔════╝██╔══██╗    ██╔════╝██╔═══██╗██╔══██╗    ██║  ██║██╔════╝██╔══██╗████╗ ████║██╔════╝██╔════╝
    ██║     ██║███████╗███████║    █████╗  ██║   ██║██████╔╝    ███████║█████╗  ██████╔╝██╔████╔██║█████╗  ███████╗
    ██║     ██║╚════██║██╔══██║    ██╔══╝  ██║   ██║██╔══██╗    ██╔══██║██╔══╝  ██╔══██╗██║╚██╔╝██║██╔══╝  ╚════██║
    ███████╗██║███████║██║  ██║    ██║     ╚██████╔╝██║  ██║    ██║  ██║███████╗██║  ██║██║ ╚═╝ ██║███████╗███████║
    ╚══════╝╚═╝╚══════╝╚═╝  ╚═╝    ╚═╝      ╚═════╝ ╚═╝  ╚═╝    ╚═╝  ╚═╝╚══════╝╚═╝  ╚═╝╚═╝     ╚═╝╚══════╝╚══════╝

              Lisa for Hermes  ·  GPU voice (ASR + TTS + chat bridge)  ·  ABHAY
```

After install finishes, open the URL it prints (usually `http://127.0.0.1:13000/chat/main`).

---

## Quick checklist after install

```bash
./scripts/verify-lisa-stack.sh
```

You want **`RESULT: READY`**. Example output is in [screenshots/verify-stack-output.txt](screenshots/verify-stack-output.txt).

| Check | What it means |
|-------|----------------|
| Ollama + model tag | Local LLM is on disk |
| Gateway → Ollama | Text chat can reply |
| Workspace bootstrap `main` | Default session exists |
| Voice bridge `:7861` | Lisa mic path is up |

---

## 1. Log in

Open Workspace in your browser. Enter the password from install (stored in `~/hermes-workspace/.env` as `HERMES_PASSWORD`).

![Workspace login](screenshots/00-login-password.png)

Click **Continue**.

![Main chat after login](screenshots/01-main-after-login.png)

---

## 2. Main chat (`/chat/main`)

After login you land on the bootstrapped **`main`** session (screenshot above). This is the default Lisa-ready chat.

**What to look for:**

| UI element | Location | Meaning |
|------------|----------|---------|
| **Model pill** | Bottom-left of composer | Shows your Ollama model (e.g. `Gemma4:E2b Gpu 32k`) |
| **Lisa** button | Bottom-right of composer | Voice on/off toggle |
| **Green dot** | Top-right of chat header | Workspace session is live |
| **Local Chat** / **main** | Session title | Bootstrap session from installer |

---

## 3. Confirm the model is correct

Click the **model controls** button (slider icon) next to the model name.

![Model selector](screenshots/02-model-selector.png)

You should see your installer model, for example:

- **Profile:** `default`
- **Model:** `ollama/gemma4:e2b-gpu-32k` (or whatever `setup-ollama-model.sh` chose)

If you see `hermes-agent` or a cloud model, run `./scripts/repair-lisa-stack.sh` and re-open chat.

**Keyboard shortcut:** `⌘⇧M` (Mac) / `Ctrl+Shift+M` (Linux) switches model from the composer.

---

## 4. Sidebar navigation

Click **Open Sidebar** (top-left chevron) to expand navigation.

![Sidebar navigation](screenshots/03-sidebar-navigation.png)

| Item | Use for Lisa |
|------|----------------|
| **New Session** | Start a fresh chat (see below) |
| **Main** | Return to bootstrapped install session |
| **Chat** | Current view |
| **Sessions** list | Switch between past chats |
| **Dashboard** | Hermes gateway status (optional) |

---

## 5. New chat — before first message

Click **New Session** (sidebar) or open `/chat/new`.

![New chat empty](screenshots/04-new-chat-before-message.png)

**Model is already set** on new chats (bootstrap patch). Check the center line:

`default · gemma4:e2b-gpu-32k`

**Lisa is visible but not ready yet** — you must send at least one text message first so Workspace creates a server session.

---

## 6. Lisa blocked until first message

Click **Lisa** on a brand-new chat **before** sending text:

![Lisa needs first message toast](screenshots/05-lisa-needs-first-message.png)

Orange toast:

> **Send a message first — then tap the Lisa mic to start voice in this chat**

This is expected. Hermes needs a real `sessionKey` on the server before the voice bridge can attach.

---

## 7. New session — after first message

Type anything and press **Enter** (or click send).

![New session with reply](screenshots/06-new-session-after-message.png)

Now:

- URL changes to `/chat/<uuid>` (real session created)
- Model stays on Ollama (not `hermes-agent`)
- **Lisa** button is fully enabled (no longer blocked)

---

## 8. How to start Lisa (voice)

**Steps:**

1. Be in a chat that has **at least one message** (main or new session).
2. Click the **Lisa** button (bottom-right of composer).
3. Allow **microphone** permission when the browser asks (first time only).
4. Speak — Lisa streams your speech → Workspace LLM → TTS reply.

![Lisa active — listening](screenshots/07-lisa-active-listening.png)

**Lisa is ON when:**

| Signal | Description |
|--------|-------------|
| Button says **Stop Lisa** | Voice mode engaged |
| Button is **green** and **pulsing** | Active voice session |
| Hover tooltip | Shows state: `Lisa: listening`, `Lisa: processing`, `Lisa: speaking`, … |
| Built-in mic icon hidden | Standard voice-note mic is replaced while Lisa is on |

**Voice states (tooltip on hover):**

| State | Meaning |
|-------|---------|
| `connecting` | Opening WebSocket to voice bridge `:7861` |
| `listening` | Mic open — speak now |
| `processing` | ASR finished, LLM thinking |
| `speaking` | TTS playing reply |
| `error` | Something failed — read toast message |

---

## 9. How to stop Lisa

Click the green **Stop Lisa** button (same control as Start).

![Lisa inactive — ready to start again](screenshots/08-lisa-inactive-ready.png)

**Lisa is OFF when:**

| Signal | Description |
|--------|-------------|
| Button says **Start Lisa** | Voice not running |
| Button is **gray/neutral** (not green) | Inactive |
| **Voice input** mic icon visible again | Standard Workspace voice note available |
| No pulse animation | Not listening |

---

## 10. Usage examples

Lisa is **voice for the same Hermes chat** you already use. There are no special wake words or slash commands — speak naturally after you click **Lisa** and the button turns green.

### Your first 5 minutes

| Step | You do | What happens |
|------|--------|----------------|
| 1 | Open `http://127.0.0.1:13000/chat/main` and log in | Session **main** loads with your Ollama model |
| 2 | Type `Hello` and press Enter | Text reply appears in the thread (confirms LLM works) |
| 3 | Click **Lisa** → **Allow** mic | Button turns green — tooltip: `Lisa: listening` |
| 4 | Say: *"What can you help me with today?"* | Tooltip: `processing` → `speaking` — you hear the reply |
| 5 | Ask a follow-up without clicking again | Lisa stays on until you click **Stop Lisa** |
| 6 | Click **Stop Lisa** | Button gray again — you can type or start voice later |

On a **new session** (`New Session` in sidebar), repeat step 2 once before step 3 — Lisa needs that first text message to create the server session.

### Example conversation (voice)

After Lisa is **on** (green), a typical back-and-forth looks like this in the chat thread:

```
You (voice):  "Summarize what Docker does in two sentences."
Lisa (TTS):   [spoken reply + same text in chat]

You (voice):  "Give me three bullet points for installing Node on Ubuntu."
Lisa (TTS):   [spoken reply + bullets in chat]

You (voice):  "Make the second bullet shorter."
Lisa (TTS):   [follow-up uses chat history — no need to repeat context]
```

**Tip:** Lisa uses the **current chat session** as context. Follow-up questions work like normal text chat.

### Sample prompts to try

| Goal | Say something like… |
|------|---------------------|
| Quick check | *"Reply with exactly the word PONG and nothing else."* |
| Explain | *"Explain what a GPU is for someone new to AI."* |
| Code help | *"Write a Python function that reads a JSON file safely."* |
| Debug | *"Why would `nvidia-smi` fail inside Docker?"* |
| Plan | *"Give me a five-step checklist to back up my home server."* |
| Rewrite | *"Turn my last answer into a shorter version for email."* |
| Brainstorm | *"List five project names for a local voice assistant."* |

### Mixing text and voice

You do **not** have to pick one mode for the whole session.

1. Start with **text** — paste logs, code, or a long prompt.
2. Click **Lisa** and ask verbally: *"What's wrong with this error?"*
3. **Stop Lisa** and edit the reply in the composer if you prefer typing the next message.

Everything stays in one session; the model sees the full thread.

### What Lisa is (and isn't)

| Lisa **is** | Lisa **is not** |
|-------------|-----------------|
| Voice in/out for Hermes Workspace chat | A separate app with its own memory |
| Powered by **your local Ollama model** | Cloud-only (no API keys required by default) |
| Good for hands-free Q&A at your desk | Always-on Alexa/Siri — you start/stop per chat |
| Same session history as text chat | A wake-word assistant across the OS |

For RAG, vision, and the full standalone Lisa product, see [lisa-realtime-voice-assistant](https://github.com/rootveda/lisa-realtime-voice-assistant).

### Voice tips

- **Pause briefly** after speaking — Lisa waits for ASR to finish before calling the LLM.
- **Quiet room** helps Nemotron ASR; fan noise near the mic can cause retries.
- **One question at a time** works best; long monologues may be split or truncated.
- Watch the **tooltip** on the Lisa button: `listening` → `processing` → `speaking` is the happy path.
- On **phone or LAN**, use HTTPS (`https://<LAN-IP>:13080/...`) or the mic will not work — see [§12](#12-https-and-microphone-lan--phones).

---

## 11. Lisa flow (diagram)

```mermaid
flowchart TD
  A[Open Workspace /chat/main] --> B[Log in with HERMES_PASSWORD]
  B --> C{New or existing chat?}
  C -->|main after install| D[Chat ready — Lisa enabled]
  C -->|New Session| E[Send first text message]
  E --> F[Session created on server]
  F --> D
  D --> G[Click Lisa]
  G --> H{Mic permission?}
  H -->|Allow| I[Green Stop Lisa — listening]
  I --> J[Speak]
  J --> K[ASR → Workspace LLM → TTS]
  K --> I
  I --> L[Click Stop Lisa]
  L --> D
  E --> M[Click Lisa before message]
  M --> N[Toast: send a message first]
```

---

## 12. HTTPS and microphone (LAN / phones)

Lisa needs the browser **microphone API**. Browsers only allow that in a **secure context**:

| Context | Mic allowed? |
|---------|----------------|
| `http://127.0.0.1:13000` | Yes — same PC, loopback |
| `http://localhost:13000` | Yes — same PC |
| `http://192.168.x.x:13000` | **No** — blocked (insecure) |
| `https://192.168.x.x:13080` | Yes — after you accept the cert |

**Symptom:** Lisa button works on your desktop, but on a phone or another laptop you get *“Microphone not allowed”*, *“NotAllowedError”*, or Lisa starts then immediately errors — usually because you opened **HTTP on the LAN IP** instead of **HTTPS on :13080**.

### What to open (bookmark this on phones)

| Device | Workspace URL | Voice WebSocket (automatic) |
|--------|---------------|-----------------------------|
| This PC only | `http://127.0.0.1:13000/chat/main` | `ws://127.0.0.1:7861/ws/mobile-voice` |
| Phone / tablet / other PC on Wi‑Fi | `https://<LAN-IP>:13080/chat/main` | `wss://<LAN-IP>:8088/ws/mobile-voice` |

Replace `<LAN-IP>` with the IP install prints (e.g. `192.168.1.104`).

**Do not** use `http://<LAN-IP>:13000` for Lisa voice on mobile — chat may load, but the mic will not.

### One-time HTTPS setup (needs sudo once)

During install, answer **yes** to *“Set up LAN HTTPS now”*, or run manually:

```bash
cd "/path/to/Hermes Voice"
sudo ./network/scripts/network-proxy.sh install "$(pwd)"
```

Alternative wrapper (same nginx sites):

```bash
./scripts/setup-lan-https.sh install
```

Print your LAN URLs anytime:

```bash
./network/scripts/network-proxy.sh print-urls
# or
./scripts/setup-lan-https.sh print-urls
```

### Accept the self-signed certificate (once per device)

The installer uses a **self-signed** cert (normal for home LAN). Browsers will warn — you must trust it **before** the mic prompt works.

1. Open `https://<LAN-IP>:13080/chat/main` on the phone/laptop.
2. Tap through the security warning:
   - **Chrome (Android):** Advanced → Proceed (unsafe) / Continue
   - **Safari (iOS):** Show Details → visit this website → Allow
   - **Chrome (desktop):** Advanced → Proceed to … (unsafe)
3. Log in with your Workspace password.
4. Send one text message, then click **Lisa** and tap **Allow** on the microphone prompt.

If you skip step 2, the mic permission never appears or Lisa fails silently.

### Firewall ports (LAN clients)

Allow inbound TCP on the machine running Lisa:

| Port | Service |
|------|---------|
| **13080** | Workspace HTTPS (nginx → :13000) |
| **8088** | Voice WSS (nginx → :7861) |
| 13000 | Direct HTTP Workspace (optional; mic blocked off localhost) |
| 7861 | Direct voice WS (optional; use WSS on LAN instead) |

### Check HTTPS is working

```bash
./scripts/verify-lisa-stack.sh
```

Look for:

```
✓ LAN HTTPS proxy  https://127.0.0.1:13080/
```

If you see `! LAN HTTPS proxy` (optional), nginx is not installed or config is stale:

```bash
sudo ./network/scripts/network-proxy.sh install "$(pwd)"
# or repair everything:
./scripts/repair-lisa-stack.sh
```

Quick probe:

```bash
curl -sk -o /dev/null -w "%{http_code}\n" https://127.0.0.1:13080/
# expect 200
```

### HTTPS / mic troubleshooting

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| Mic works on PC, not on phone | Opened `http://LAN-IP:13000` | Use `https://LAN-IP:13080/chat/main` |
| “Not allowed to use microphone” | Insecure HTTP context | Switch to HTTPS URL above |
| No mic prompt at all | Cert not accepted | Open HTTPS URL first; accept warning |
| Lisa error right after Start | Voice bridge down or WSS blocked | `./scripts/voice_stack.sh status`; open firewall **8088** |
| `! LAN HTTPS` in verify | nginx missing or stale cert path | `sudo ./network/scripts/network-proxy.sh install "$(pwd)"` |
| HTTPS page won’t load | Firewall or nginx down | `sudo systemctl status nginx`; allow **13080** |
| Works on Wi‑Fi, not guest network | Client isolation | Use same subnet as the GPU PC |
| Installed HTTPS earlier, broke after git pull | Old nginx path to certs | `sudo ./network/scripts/network-proxy.sh install "$(pwd)"` (rewrites sites) |

### Install flags (reference)

| Flag | Effect |
|------|--------|
| `--lan` | Bind Workspace on `0.0.0.0`, print LAN IP |
| `--yes-lan-https` | Install nginx HTTPS without prompting |
| `--yes-all` | LAN + HTTPS + full stack (non-interactive) |

---

## 13. Troubleshooting

| Symptom | Fix |
|---------|-----|
| No **Lisa** button | Re-run integrate: `./scripts/install.sh --integrate --workspace ~/hermes-workspace` |
| Model is `hermes-agent` | `./scripts/repair-lisa-stack.sh` + rebuild workspace |
| Lisa toast “send message first” | Normal on `/chat/new` — send one text message |
| **Mic blocked on phone / LAN** | Use `https://<LAN-IP>:13080/chat/main` — see [§12 HTTPS and microphone](USER_GUIDE.md#12-https-and-microphone-lan--phones) |
| **Mic works on PC, not on Wi‑Fi device** | Do not use `http://LAN-IP:13000`; run `sudo ./network/scripts/network-proxy.sh install "$(pwd)"` |
| Lisa error on start | Check `./scripts/voice_stack.sh status` and `/tmp/hermes-voice-bridge.log` |
| Chat empty / no reply | `./scripts/configure-hermes-ollama-gateway.sh` then restart stack |
| Stack unsure | `./scripts/verify-lisa-stack.sh` |

---

## Regenerate screenshots

With the stack running locally:

```bash
# one-time: python venv with selenium + httpx
python3 -m venv /tmp/lisa-screenshot-venv
/tmp/lisa-screenshot-venv/bin/pip install selenium httpx

/tmp/lisa-screenshot-venv/bin/python scripts/capture-workspace-screenshots.py
```

Output: `docs/screenshots/*.png`

---

## Screenshot index

| # | File | Shows |
|---|------|-------|
| 00 | `00-login-password.png` | Password gate (empty form) |
| 01 | `01-main-after-login.png` | Main chat right after login (sidebar collapsed) |
| 02 | `02-model-selector.png` | Chat controls open — Ollama model confirmed |
| 03 | `03-sidebar-navigation.png` | Sidebar + New Session |
| 04 | `04-new-chat-before-message.png` | New session splash |
| 05 | `05-lisa-needs-first-message.png` | Lisa blocked + toast |
| 06 | `06-new-session-after-message.png` | New session working |
| 07 | `07-lisa-active-listening.png` | Lisa ON (green) |
| 08 | `08-lisa-inactive-ready.png` | Lisa OFF (gray) |
| — | `installer-banner.txt` | Terminal ASCII banner |
| — | `verify-stack-output.txt` | Example `verify-lisa-stack.sh` output |
