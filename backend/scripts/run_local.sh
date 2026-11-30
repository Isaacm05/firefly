#!/bin/bash
# Starts the local grounding API on http://127.0.0.1:8000 for the Mac and Windows clients.
# Needs backend/.env with GEMINI_API_KEY (copy backend/.env.example). Type what the helper said into this
# terminal and press Enter: the next /plan uses it in place of the instruction the client sends.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d .venv ] || { python3 -m venv .venv && .venv/bin/pip install -q -r requirements-dev.txt; }
exec .venv/bin/python src/app.py
