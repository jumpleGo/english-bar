# Разбор «как построено» по-русски для фраз «Полиглота»: add_lit.py <lang>
import json, os, subprocess, sys

lang = sys.argv[1]
name = {"zh": "Chinese", "es": "Spanish", "de": "German", "fr": "French"}[lang]
path = os.path.join(os.path.dirname(__file__), "..", "Content", f"{lang}.json")
items = json.load(open(path))
env = {"HOME": os.environ["HOME"], "USER": os.environ["USER"], "LANG": "en_US.UTF-8",
       "PATH": f'{os.environ["HOME"]}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin'}

todo = [i for i in items if not i.get("lit")]
for start in range(0, len(todo), 40):
    batch = todo[start:start + 40]
    rows = [{"text": i["en"], "ru": i["ru"]} for i in batch]
    prompt = f"""For each {name} phrase write a very short Russian breakdown of how it is built for a Russian beginner:
word-by-word literal meaning plus the key grammar point if any. Example for Spanish "¿Dónde está el baño?":
"где + находится + (артикль) туалет — «где туалет?»". Keep each under 120 characters, in Russian.
Reply ONLY with a JSON object mapping each original phrase text to its breakdown.
Phrases: {json.dumps(rows, ensure_ascii=False)}"""
    r = subprocess.run([f'{os.environ["HOME"]}/.local/bin/claude', "-p", "--output-format", "text", "--", prompt],
                       capture_output=True, text=True, env=env, timeout=400)
    raw = r.stdout
    try:
        m = json.loads(raw[raw.find("{"):raw.rfind("}") + 1])
    except Exception:
        print("parse fail", lang, start, flush=True); continue
    for i in batch:
        if m.get(i["en"]): i["lit"] = m[i["en"]]
    json.dump(items, open(path, "w"), ensure_ascii=False, indent=1)
    print(lang, "разбор", start + len(batch), "/", len(todo), flush=True)
