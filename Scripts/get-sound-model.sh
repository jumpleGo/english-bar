#!/bin/bash
# Готовит модель произношения для iPhone: скачивает wav2vec2 (Apache-2.0) и CMUdict (BSD),
# переводит в Core ML с весами int8 и кладёт в ios/Sound (в git не хранится, ~300 МБ).
# Нужны uv и Xcode; временно займёт ~3 ГБ. Готовые файлы повторно не качает.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=ios/Sound
[ -d "$OUT/PhonemeNet.mlpackage" ] && [ -f "$OUT/vocab.json" ] && [ -f "$OUT/cmudict.txt" ] && { echo "Модель уже на месте: $OUT"; exit 0; }
mkdir -p "$OUT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
HF=https://huggingface.co/facebook/wav2vec2-lv-60-espeak-cv-ft/resolve/main
CMU=https://raw.githubusercontent.com/cmusphinx/cmudict/master
curl -fL -o "$OUT/vocab.json" $HF/vocab.json &
curl -fL -o "$OUT/cmudict.txt" $CMU/cmudict.dict &
curl -fL -o "$OUT/cmudict-LICENSE.txt" $CMU/LICENSE &
curl -fL -o "$TMP/config.json" $HF/config.json &
curl -fL -o "$TMP/pytorch_model.bin" $HF/pytorch_model.bin &
for j in $(jobs -p); do wait "$j"; done
uv run -q --python 3.12 --with "torch==2.7.*" --with "transformers<5" --with coremltools --with "numpy<2.4" \
  python Scripts/sound_model.py "$TMP" "$OUT/PhonemeNet.mlpackage"
echo "Готово: $OUT"
