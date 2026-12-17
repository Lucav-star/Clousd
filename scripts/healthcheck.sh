#!/usr/bin/env bash
set -euo pipefail

PORT="${PORT:-8080}"
curl -fsS --max-time 3 "http://127.0.0.1:${PORT}/health" >/dev/null
