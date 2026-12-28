#!/usr/bin/env python3
"""Makes a sample library from a few pictures: folders, dates, a portrait phone picture, a broken file.
make_sample.py <source pictures> <target folder> [count]     needs Pillow
With a count above 1000 the files are hard links, so 50 000 pictures take almost no room."""
import os, random, sys
from PIL import Image
src, out, n = sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 60
base = [Image.open(os.path.join(src, f)).convert("RGB") for f in sorted(os.listdir(src)) if f.lower().endswith(".jpg")]
random.seed(7)
folders = ["Mountains", "Mountains/Tatras", "Desert", "Phone"]
for f in folders: os.makedirs(os.path.join(out, f), exist_ok=True)
unique = []
for i in range(min(n, 200)):
    im = base[i % len(base)].copy(); w, h = im.size
    if i % 5 == 1: im = im.crop((w // 3, 0, w // 3 + h * 2 // 3, h))
    if i % 11 == 3: im = im.crop((0, h // 3, w, h * 2 // 3))
    ex = Image.Exif(); ex[271] = "Google"; ex[272] = "Pixel 9 Pro"
    if i % 7 == 2: im = im.rotate(90, expand=True); ex[274] = 6
    stamp = "2026:%02d:%02d %02d:%02d:10" % (random.randint(5, 12), random.randint(1, 28), random.randint(6, 21), random.randint(0, 59))
    ex.get_ifd(0x8769)[36867] = stamp
    p = os.path.join(out, folders[i % 4], "p%d-%03d.jpg" % (i % len(base) + 1, i)); im.save(p, quality=88, exif=ex); unique.append(p)
for i in range(len(unique), n):
    d = os.path.join(out, "Many", "%03d" % (i // 500)); os.makedirs(d, exist_ok=True)
    p = os.path.join(d, "m%05d.jpg" % i)
    if not os.path.exists(p): os.link(unique[i % len(unique)], p)
open(os.path.join(out, "Phone", "broken.jpg"), "wb").write(b"not a picture")
