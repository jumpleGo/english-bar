# Сервер озвучки Kokoro: модель загружается один раз и держится в памяти.
# Аргументы: <папка-модели>. Вход: JSON-строки {"text", "out", "voice", "lang", "parts"}; выход: "ok <out>" или "err <out>".
# parts — реплики диалога [{"text", "voice"}]: озвучиваются своими голосами и склеиваются с паузой
import json
import os
import sys

import numpy as np
import soundfile as sf
from kokoro_onnx import Kokoro

model_dir = sys.argv[1]
k = Kokoro(f"{model_dir}/kokoro-v1.0.onnx", f"{model_dir}/voices-v1.0.bin")
print("ready", flush=True)

for line in sys.stdin:
    try:
        job = json.loads(line)
        parts = job.get("parts") or [{"text": job["text"], "voice": job["voice"]}]
        chunks, rate = [], 24000
        for i, p in enumerate(parts):
            s, rate = k.create(p["text"], voice=p["voice"], speed=0.95, lang=job["lang"])
            if i:
                chunks.append(np.zeros(int(rate * 0.35), dtype=s.dtype))
            chunks.append(s)
        samples = np.concatenate(chunks)
        tmp = job["out"] + ".tmp.wav"
        sf.write(tmp, samples, rate)
        os.replace(tmp, job["out"])
        print("ok", job["out"], flush=True)
    except Exception as e:  # одна битая фраза не останавливает сервер
        print("err", job.get("out", "") if isinstance(job, dict) else "", flush=True)
        print(e, file=sys.stderr, flush=True)
