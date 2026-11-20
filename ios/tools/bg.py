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


# Размеры не больше самого виджета в пикселях (iPhone ×3), иначе iOS показывает заглушку
def crop_ratio(img, ratio, cx):
    w, h = img.size
    if w / h > ratio:
        nw = int(h * ratio); x0 = min(max(0, int(w * cx - nw / 2)), w - nw)
        return img.crop((x0, 0, x0 + nw, h))
    nh = int(w / ratio); y0 = (h - nh) // 2
    return img.crop((0, y0, w, y0 + nh))


save(f"bg_{theme}_wide", crop_ratio(im, 1000 / 465, 0.5).resize((1000, 465), Image.LANCZOS))
save(f"bg_{theme}_large", crop_ratio(im, 1.0, 0.62).resize((1000, 1000), Image.LANCZOS))
save(f"bg_{theme}_small", crop_ratio(im, 1.0, 0.62).resize((450, 450), Image.LANCZOS))
print("ok", theme)
