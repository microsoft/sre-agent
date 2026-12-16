#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../recipes/servicenow-extensibility"
pwsh -NoLogo -NoProfile -File tests/Test-Recipe.ps1
python3 tests/test_write_guard.py
az bicep build --file infra/main.bicep --stdout > /dev/null
