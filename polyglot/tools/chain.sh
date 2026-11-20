#!/bin/bash
# Озвучка языков по мере готовности баз (не больше двух тяжёлых процессов одновременно)
cd "$(dirname "$0")"
RUN="uv run -q --python 3.12 --with kokoro-onnx --with soundfile --with misaki[zh] --with piper-tts python gen_audio.py"
while pgrep -f "gen_audio.py zh" >/dev/null; do sleep 10; done
for l in es de fr; do
  until grep -q "^$l c1" gen.log || { [ "$l" = fr ] && ! pgrep -f gen_content.py >/dev/null; }; do sleep 15; done
  $RUN $l > audio_$l.log 2>&1
done
echo "chain done" > chain.done
