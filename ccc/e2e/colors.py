#!/usr/bin/env python3
"""How much of a screenshot is plain red and plain green, and where.

  colors.py PNG              print the shares and the centres
  colors.py PNG both         exit 0 when red is left of green, side by side
  colors.py PNG red          exit 0 when there is red and no green
  colors.py PNG green        exit 0 when there is green and no red

The two monitors of the test computer are filled with these colours (see
monitors.sh), so this tells which of them a phone is showing.
"""
import sys

from PIL import Image

STEP = 3


def measure(path):
    img = Image.open(path).convert("RGB")
    w, h = img.size
    px = img.load()
    total = 0
    found = {"red": [0, 0, 0], "green": [0, 0, 0]}
    for y in range(0, h, STEP):
        for x in range(0, w, STEP):
            r, g, b = px[x, y]
            total += 1
            if r > 170 and g < 90 and b < 90:
                f = found["red"]
            elif g > 170 and r < 90 and b < 90:
                f = found["green"]
            else:
                continue
            f[0] += 1
            f[1] += x
            f[2] += y
    out = {}
    for name, (n, sx, sy) in found.items():
        out[name] = (n / total, (sx / n / w) if n else 0.0, (sy / n / h) if n else 0.0)
    return out


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    m = measure(sys.argv[1])
    (rs, rx, ry), (gs, gx, gy) = m["red"], m["green"]
    print("red %.3f at %.2f,%.2f  green %.3f at %.2f,%.2f" % (rs, rx, ry, gs, gx, gy))
    want = sys.argv[2] if len(sys.argv) > 2 else ""
    if want == "both":
        return 0 if rs > 0.02 and gs > 0.02 and gx - rx > 0.15 and abs(gy - ry) < 0.08 else 1
    if want == "red":
        return 0 if rs > 0.05 and gs < 0.003 else 1
    if want == "green":
        return 0 if gs > 0.05 and rs < 0.003 else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
