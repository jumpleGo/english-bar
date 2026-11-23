#!/usr/bin/env python3
# Хук UserPromptSubmit: английские сообщения пользователя Claude Code → журнал для ночного разбора
import json, os, re, sys, time

try:
    text = (json.load(sys.stdin).get("prompt") or "").strip()
except Exception:
    sys.exit(0)

latin = len(re.findall(r"[A-Za-z]", text))
cyr = len(re.findall(r"[А-Яа-яЁё]", text))
# Только живой английский: минимум 3 слова, латиницы явно больше кириллицы, без вставок кода
if len(text.split()) < 3 or latin < 10 or latin < cyr * 4 or "```" in text:
    sys.exit(0)

path = os.path.expanduser("~/Library/Application Support/EnglishBar/chat.jsonl")
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "a", encoding="utf-8") as f:
    f.write(json.dumps({"t": time.time(), "text": text[:2000]}, ensure_ascii=False) + "\n")
