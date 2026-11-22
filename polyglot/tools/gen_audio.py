# Озвучка базы «Полиглота» заранее: Kokoro (китайский через misaki, испанский, французский), Piper (немецкий)
# Запуск: uv run --python 3.12 --with kokoro-onnx --with soundfile --with "misaki[zh]" --with piper-tts python gen_audio.py <lang>
import hashlib, json, os, re, subprocess, sys, tempfile
import numpy as np
import soundfile as sf

# Метки говорящих диалога («A:», «B -», «Tom:») — как Dialogue.parse в EnglishBarCore
LABEL = re.compile(r'(?:^|(?<=[\n.!?。！？…"”»)]))[ \t]*(?:([A-Z])[ \t]*(?:[:：]|[ \t][-–—](?=[ \t]))|([A-Z][a-z]{1,14})[ \t]*[:：])[ \t]*', re.M)


def dialogue(text):
    """Реплики [(говорящий, текст)] или None, если это не диалог."""
    ms = list(LABEL.finditer(text))
    if len(ms) < 2 or text[:ms[0].start()].strip():
        return None
    names, lines = [], []
    for i, m in enumerate(ms):
        body = text[m.end():ms[i + 1].start() if i + 1 < len(ms) else len(text)].strip()
        if not body:
            continue
        name = m.group(1) or m.group(2)
        if name not in names:
            names.append(name)
        lines.append((names.index(name), body))
    return lines if len(names) >= 2 else None

lang = sys.argv[1]
root = os.path.join(os.path.dirname(__file__), "..")
items = json.load(open(os.path.join(root, "Content", f"{lang}.json")))
out_dir = os.path.join(root, "Audio", lang)
os.makedirs(out_dir, exist_ok=True)
support = os.path.expanduser("~/Library/Application Support/EnglishBar")


def name(text):
    return hashlib.sha256(text.encode()).hexdigest()[:24] + ".m4a"


texts = []
for it in items:
    for t in (it["en"], it.get("ex") or ""):
        if t and t not in texts and not os.path.exists(os.path.join(out_dir, name(t))):
            texts.append(t)
print(lang, "к озвучке:", len(texts), flush=True)

if lang == "de":
    from piper import PiperVoice
    voice = PiperVoice.load(f"{support}/piper/de_DE-thorsten-high.onnx")

    def synth(text, wav):
        import wave
        with wave.open(wav, "wb") as w:
            voice.synthesize_wav(text, w)
else:
    from kokoro_onnx import Kokoro
    k = Kokoro(f"{support}/kokoro/kokoro-v1.0.onnx", f"{support}/kokoro/voices-v1.0.bin")
    if lang == "zh":
        from misaki import zh
        g2p = zh.ZHG2P()
    cfg = {"zh": "zf_xiaoxiao", "es": "ef_dora", "fr": "ff_siwis"}[lang]
    kl = {"es": "es", "fr": "fr-fr"}.get(lang)

    def synth(text, wav):
        if lang == "zh":
            ph, _ = g2p(text)
            s, r = k.create(ph, voice=cfg, speed=0.9, is_phonemes=True)
        else:
            s, r = k.create(text, voice=cfg, speed=0.92, lang=kl)
        sf.write(wav, s, r)

# Голос собеседника в диалогах: другой пол
partner = {"zh": "zm_yunxi", "es": "em_alex", "fr": "ff_siwis"}

for i, t in enumerate(texts):
    wav = tempfile.mktemp(suffix=".wav")
    try:
        lines = dialogue(t)
        if lines and lang != "de":
            # Диалог: метки не читаем, реплики разными голосами с паузой между ними
            main, chunks, rate = cfg, [], 24000
            for n, (who, line) in enumerate(lines):
                cfg = main if who % 2 == 0 else partner[lang]
                synth(line, wav)
                s, rate = sf.read(wav, dtype="float32")
                if n:
                    chunks.append(np.zeros(int(rate * 0.35), dtype="float32"))
                chunks.append(s)
            cfg = main
            sf.write(wav, np.concatenate(chunks), rate)
        elif lines:
            synth(" ".join(l for _, l in lines), wav)
        else:
            synth(t, wav)
        # Сжимаем в m4a: ~15 КБ на фразу
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "48000", wav, os.path.join(out_dir, name(t))], check=True)
    except Exception as e:
        print("err", t, e, flush=True)
    finally:
        if os.path.exists(wav): os.remove(wav)
    if i % 50 == 0: print(lang, i, "/", len(texts), flush=True)
print(lang, "готово", flush=True)
