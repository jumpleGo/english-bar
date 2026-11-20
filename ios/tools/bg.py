# Фон виджета из картинки 16:9: bg.py <тема> <файл> → широкий (2.15:1) и квадратный кадр в Widget/Assets.xcassets
import json
import os
import sys

from PIL import Image

theme, src = sys.argv[1], sys.argv[2]
im = Image.open(src).convert("RGB")
w, h = im.size
root = os.path.join(os.path.dirname(__file__), "..", "Widget", "Assets.xcassets")


def save(name, img):
    d = os.path.join(root, f"{name}.imageset")
    os.makedirs(d, exist_ok=True)
    img.save(os.path.join(d, f"{name}.jpg"), quality=88)
    json.dump({"images": [{"filename": f"{name}.jpg", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}},
              open(os.path.join(d, "Contents.json"), "w"))


# Широкий: по центру по высоте, вся ширина
wide_h = int(w / 2.15)
y0 = (h - wide_h) // 2
save(f"bg_{theme}_wide", im.crop((0, y0, w, y0 + wide_h)).resize((1100, int(1100 / 2.15)), Image.LANCZOS))
# Квадрат: правее центра, чтобы попали украшения, а слева осталось место под текст
x0 = max(0, int(w * 0.62 - h / 2))
save(f"bg_{theme}_square", im.crop((x0, 0, x0 + h, h)).resize((800, 800), Image.LANCZOS))
print("ok", theme)
