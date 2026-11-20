# Озвучка базы «Полиглота» заранее: Kokoro (китайский через misaki, испанский, французский), Piper (немецкий)
# Запуск: uv run --python 3.12 --with kokoro-onnx --with soundfile --with "misaki[zh]" --with piper-tts python gen_audio.py <lang>
import hashlib, json, os, subprocess, sys, tempfile
import soundfile as sf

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

for i, t in enumerate(texts):
    wav = tempfile.mktemp(suffix=".wav")
    try:
        synth(t, wav)
        # Сжимаем в m4a: ~15 КБ на фразу
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "48000", wav, os.path.join(out_dir, name(t))], check=True)
    except Exception as e:
        print("err", t, e, flush=True)
    finally:
        if os.path.exists(wav): os.remove(wav)
    if i % 50 == 0: print(lang, i, "/", len(texts), flush=True)
print(lang, "готово", flush=True)
