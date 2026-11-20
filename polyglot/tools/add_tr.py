# Подсказка чтения русскими буквами с ударением для es/de/fr: add_tr.py <lang>
import json, os, subprocess, sys

lang = sys.argv[1]
name = {"es": "Spanish", "de": "German", "fr": "French"}[lang]
path = os.path.join(os.path.dirname(__file__), "..", "Content", f"{lang}.json")
items = json.load(open(path))
env = {"HOME": os.environ["HOME"], "USER": os.environ["USER"], "LANG": "en_US.UTF-8",
       "PATH": f'{os.environ["HOME"]}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin'}

todo = [i for i in items if not i.get("tr")]
for start in range(0, len(todo), 60):
    batch = todo[start:start + 60]
    texts = [i["en"] for i in batch]
    prompt = f"""For each {name} phrase write how a Russian speaker should read it aloud, in Russian Cyrillic letters,
as close to real native pronunciation as possible, with the stressed vowel marked by the combining acute accent (U+0301), e.g. "бонжу́р".
Reply ONLY with a JSON object mapping each original phrase to its reading.
Phrases: {json.dumps(texts, ensure_ascii=False)}"""
    r = subprocess.run([f'{os.environ["HOME"]}/.local/bin/claude', "-p", "--output-format", "text", "--", prompt],
                       capture_output=True, text=True, env=env, timeout=400)
    raw = r.stdout
    try:
        m = json.loads(raw[raw.find("{"):raw.rfind("}") + 1])
    except Exception:
        print("parse fail", lang, start, flush=True); continue
    for i in batch:
        if m.get(i["en"]): i["tr"] = m[i["en"]]
    json.dump(items, open(path, "w"), ensure_ascii=False, indent=1)
    print(lang, "транскрипция", start + len(batch), "/", len(todo), flush=True)
