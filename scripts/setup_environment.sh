#!/usr/bin/env bash
# Create .venv and install all Lisa Python dependencies (voice bridge, downloads, tests).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LISA_REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${LISA_REPO_ROOT}"

# shellcheck source=lib/venv.sh
source "${SCRIPT_DIR}/lib/venv.sh"

if ! command -v uv >/dev/null 2>&1; then
  echo "  Installing uv (Python package manager)…"
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="${HOME}/.local/bin:${PATH}"
fi

if [ ! -x "${LISA_VENV}/bin/python" ]; then
  echo "  → Creating Python venv at ${LISA_VENV} (Python 3.12)…"
  rm -rf "${LISA_VENV}"
  uv venv "${LISA_VENV}" --python 3.12
fi

lisa_activate_venv

if "${LISA_VENV}/bin/python" -c "import pipecat" >/dev/null 2>&1; then
  echo "  ok     pipecat already installed"
else
  echo "  → Installing Lisa Python packages into venv…"
  uv pip install -e ".[dev]" 2>/dev/null || uv pip install -e .
  uv pip install "pipecat-ai[openai,silero,webrtc]" python-dotenv fastapi uvicorn pytest httpx pytest-asyncio huggingface_hub tqdm
fi

lisa_require_venv

echo "  ✓ Python venv ready: ${LISA_VENV}"
"$(lisa_venv_python)" -c "import pipecat; print('  pipecat:', pipecat.__version__ if hasattr(pipecat,'__version__') else 'ok')"
echo "  All Lisa Python tools use: ${LISA_VENV}/bin/python"
