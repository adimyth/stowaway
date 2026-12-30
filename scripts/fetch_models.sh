#!/bin/bash
# Downloads TinyASR's speech models (Apache 2.0) from Telegram's public repository into Models/.
#   scripts/fetch_models.sh            the ten model files the app's 26 languages need (about 400 MB unpacked)
#   scripts/fetch_models.sh hi-mr-ur   only the named files, plus the two small helpers every build needs
set -euo pipefail
cd "$(dirname "$0")/.."
BASE="https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models"
MODELS=("$@")
if [ ${#MODELS[@]} -eq 0 ]; then
    MODELS=(en-ru-uk hi-mr-ur zh en-es-it-pt fr-de ar id-ms ja gu-bn-pa-si-or-as ta-te-kn-ml)
fi
mkdir -p Models
fetch() {  # fetch <name on the server> <name in Models/>
    if [ -s "Models/$2" ]; then echo "have $2"; return; fi
    echo "fetching $2"
    curl -fL --retry 3 -o "Models/$2.gz" "$BASE/$1.gz"
    gunzip -f "Models/$2.gz"
}
for m in "${MODELS[@]}"; do fetch "$m.tzf" "$m.tzf"; done
fetch silero_vad.onnx silero_vad.onnx
fetch tinylid.bin tinylid.bin
du -sh Models
