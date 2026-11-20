# Сервер озвучки Kokoro: модель загружается один раз и держится в памяти.
# Аргументы: <папка-модели>. Вход: JSON-строки {"text", "out", "voice", "lang"}; выход: "ok <out>" или "err <out>".
import json
import os
import sys

import soundfile as sf
from kokoro_onnx import Kokoro

model_dir = sys.argv[1]
k = Kokoro(f"{model_dir}/kokoro-v1.0.onnx", f"{model_dir}/voices-v1.0.bin")
print("ready", flush=True)

for line in sys.stdin:
    try:
        job = json.loads(line)
        samples, rate = k.create(job["text"], voice=job["voice"], speed=0.95, lang=job["lang"])
        tmp = job["out"] + ".tmp.wav"
        sf.write(tmp, samples, rate)
        os.replace(tmp, job["out"])
        print("ok", job["out"], flush=True)
    except Exception as e:  # одна битая фраза не останавливает сервер
        print("err", job.get("out", "") if isinstance(job, dict) else "", flush=True)
        print(e, file=sys.stderr, flush=True)
