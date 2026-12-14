#!/usr/bin/env bash
# Generate the ignored Core ML resource used by the vocal separation slider.
# Requires Python 3.11. Set VOLNA_PYTHON to use a different executable.
set -euo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/volna-vocal.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
VENV="$WORK/venv"
MODEL="Kim_Vocal_2"
URL="https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/$MODEL.onnx"

"${VOLNA_PYTHON:-python3.11}" -m venv "$VENV"
if [ "$(uname -s)" = Darwin ]; then
    "$VENV/bin/python" -m pip install torch==2.5.0 torchvision==0.20.0
else
    "$VENV/bin/python" -m pip install torch==2.5.0 torchvision==0.20.0 \
        --index-url https://download.pytorch.org/whl/cpu
fi
"$VENV/bin/python" -m pip install onnx==1.17.0 onnxruntime==1.20.1 \
    onnx2torch==1.5.15 coremltools==8.3.0 'numpy<2.1'

mkdir "$WORK/out"
curl --fail --location --silent --show-error --retry 3 -o "$WORK/$MODEL.onnx" "$URL"
"$VENV/bin/python" "$SRC/tools/convert_vocal_model.py" "$WORK/$MODEL.onnx" "$WORK/out"

TARGET="$SRC/Sources/Volna/Resources/VocalModel"
test -s "$WORK/out/VocalModel.mlpackage/Manifest.json"
rm -rf "$TARGET"
mkdir -p "$(dirname "$TARGET")"
cp -R "$WORK/out/VocalModel.mlpackage" "$TARGET"
