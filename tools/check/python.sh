#!/bin/bash
# The page Python runs in and the installer, as HubKit/PythonPage.swift has them, with the real Pyodide and PyPI, in Chromium.
# What only a phone shows: whether WebKit takes the page from python://phone. About a minute.
set -u; d=$(cd "$(dirname "$0")" && pwd); keep=${PYTHON_KEEP:-$(mktemp -d)}; port=${PORT:-8793}; mkdir -p "$keep"
python3 "$d/python/serve.py" "$keep" "$port" & s=$!; trap 'kill $s' EXIT; sleep 1
timeout 170 node "$d/python/try.js" "$port"
