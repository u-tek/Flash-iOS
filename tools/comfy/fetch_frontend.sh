#!/usr/bin/env bash
# Fetches the official ComfyUI frontend (PyPI: comfyui-frontend-package) into $1,
# without source maps (they are 2/3 of its size and only help debugging).
#   tools/comfy/fetch_frontend.sh FlashMoE-iOS/ComfyUIWeb [version]
set -euo pipefail
out="${1:?output folder}"
version="${2:-1.61.21}"
tmp="$(mktemp -d)"
python3 -m pip download --quiet --no-deps --only-binary=:all: -d "$tmp" "comfyui-frontend-package==$version"
python3 - "$tmp" <<'PY'
import sys, zipfile, glob
z = zipfile.ZipFile(glob.glob(sys.argv[1] + "/*.whl")[0])
z.extractall(sys.argv[1] + "/x")
PY
rm -rf "$out"
mkdir -p "$(dirname "$out")"
cp -R "$tmp/x/comfyui_frontend_package/static" "$out"
find "$out" -name '*.map' -delete
echo "$version" > "$out/.frontend-version"
du -sh "$out"
rm -rf "$tmp"
