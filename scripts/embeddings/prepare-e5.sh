#!/bin/bash
# Explicit one-time install of public model files and binary Python wheels.
# The app and the test suite never invoke this script.
set -euo pipefail
umask 077
if ! python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 12))'; then
    echo "Use Python 3.12 or newer with binary wheels for this Mac." >&2
    exit 1
fi
cd "$(dirname "$0")/../.."
mkdir -p .build/e5
cd .build/e5
revision=614241f622f53c4eeff9890bdc4f31cfecc418b3
base="https://huggingface.co/intfloat/multilingual-e5-small/resolve/$revision/onnx"

download_model_file() {
    local name="$1" hash="$2" file
    if [[ -f "$name" ]] && printf '%s  %s\n' "$hash" "$name" | shasum -a 256 --status -c -; then
        printf 'Verified %s\n' "$name"
        return
    fi
    file="$(mktemp "$name.XXXXXXXX")"
    if curl -q --fail --silent --show-error --location --retry 2 --proto '=https' --proto-redir '=https' \
        --output "$file" "$base/$name" &&
        printf '%s  %s\n' "$hash" "$file" | shasum -a 256 -c -; then
        mv "$file" "$name"
    else
        if [[ -f "$file" ]]; then rm -- "$file"; fi
        echo "Failed to fetch or verify $name." >&2
        exit 1
    fi
}

download_model_file tokenizer.json 0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39
download_model_file model.onnx ca456c06b3a9505ddfd9131408916dd79290368331e7d76bb621f1cba6bc8665

python3 -I -m venv venv
PIP_CONFIG_FILE=/dev/null venv/bin/python -I -m pip --isolated --disable-pip-version-check --no-cache-dir install \
    --only-binary=:all: --index-url https://pypi.org/simple \
    numpy==2.5.5 tokenizers==0.23.3 onnxruntime==1.32.0
echo "Ready. Start the optional local server from the Daymark project directory."
echo ".build/e5/venv/bin/python -I -B scripts/embeddings/serve-e5.py"
