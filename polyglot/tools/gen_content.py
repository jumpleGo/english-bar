# Генерация стартовой базы для «Полиглота» через локальный claude -p
# Запуск: python3 gen_content.py <lang> → polyglot/Content/<lang>.json
import json, os, subprocess, sys

LANGS = {
    "zh": ("Mandarin Chinese (simplified characters)", True),
    "es": ("Spanish (Spain/neutral)", False),
    "de": ("German", False),
    "fr": ("French", False),
}
TOPICS = ["travel", "cafe", "everyday", "smalltalk", "work", "words"]
LEVELS = ["a2", "b1", "b2", "c1"]  # внутренние уровни ядра: a2≈A1-A2, b1, b2, c1≈B2+
LEVEL_HINT = {"a2": "A1-A2 beginner", "b1": "B1", "b2": "B2", "c1": "B2-C1"}

lang = sys.argv[1]
name, pinyin = LANGS[lang]
out_dir = os.path.join(os.path.dirname(__file__), "..", "Content")
out = os.path.join(out_dir, f"{lang}.json")
items = json.load(open(out)) if os.path.exists(out) else []
known = {i["en"] for i in items}

env = {"HOME": os.environ["HOME"], "USER": os.environ["USER"], "LANG": "en_US.UTF-8",
       "PATH": f'{os.environ["HOME"]}/.local/bin:/opt/homebrew/bin:/usr/bin:/bin'}

for level in LEVELS:
    if sum(1 for i in items if i["level"] == level) >= 45:
        continue
    tr = ' "tr": pinyin with tone marks,' if pinyin else ""
    prompt = f"""Create 50 useful items for a Russian speaker learning {name} at {LEVEL_HINT[level]} level.
Mix: ~70% natural spoken phrases a native would really say, ~30% frequent words. Spread across topics: {", ".join(TOPICS)}.
Short items (phrases up to ~8 words). Natural Russian translations. Do not repeat: {"; ".join(list(known)[:120])}
Reply ONLY with a JSON array of objects: {{"kind": "phrase"|"word", "en": "text in {name}",{tr} "ru": "Russian translation", "ex": "short example sentence in {name}", "topic": one of {TOPICS}}}"""
    r = subprocess.run([f'{os.environ["HOME"]}/.local/bin/claude', "-p", "--output-format", "text", "--", prompt],
                       capture_output=True, text=True, env=env, timeout=400)
    raw = r.stdout
    s, e = raw.find("["), raw.rfind("]")
    try:
        rows = json.loads(raw[s:e + 1])
    except Exception:
        print("parse fail", lang, level, raw[:200]); continue
    for row in rows:
        if not row.get("en") or row["en"] in known or row.get("topic") not in TOPICS:
            continue
        row["level"] = level
        known.add(row["en"]); items.append(row)
    json.dump(items, open(out, "w"), ensure_ascii=False, indent=1)
    print(lang, level, "итого", len(items), flush=True)
