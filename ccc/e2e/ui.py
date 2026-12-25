#!/usr/bin/env python3
"""Drives the app on an Android emulator through adb and the accessibility tree.

  ui.py SERIAL shot NAME                 screenshot + tree into $E2E_OUT
  ui.py SERIAL has REGEX                 exit 0 when something on screen matches
  ui.py SERIAL wait REGEX [SECONDS]      wait for a match (default 30 s)
  ui.py SERIAL gone REGEX [SECONDS]      wait until nothing matches
  ui.py SERIAL tap REGEX [SECONDS]       wait for a match and tap its centre
  ui.py SERIAL tapany REGEX...           tap the first of several that is on screen now
  ui.py SERIAL type FIELD TEXT           tap a text field and type; FIELD is its number
                                         (0-based) or a REGEX for its label
  ui.py SERIAL checked                   exit 0 when a switch on screen is on
  ui.py SERIAL drag X1 Y1 X2 Y2 [MS]     one finger across the screen, in pixels, as real
                                         touch events (what `input swipe` sends, the
                                         session page takes for two fingers)
  ui.py SERIAL tapbar N                  tap the N-th (0-based, from the left) button
                                         without a label in the lowest row of them
  ui.py SERIAL texts                     print what is on screen, one item per line

REGEX is searched in the text and the description of every element. Add
--not REGEX2 to skip elements that also match REGEX2. Every step is appended to
$E2E_OUT/steps.log, and a failed step leaves a screenshot and the tree there.
"""
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

OUT = os.environ.get("E2E_OUT", "e2e-out")
os.makedirs(OUT, exist_ok=True)


def adb(serial, *args, binary=False, timeout=60):
    res = subprocess.run(["adb", "-s", serial, *args], capture_output=True, timeout=timeout)
    return res.stdout if binary else res.stdout.decode("utf-8", "replace")


def log(serial, msg):
    line = "%s %s %s" % (time.strftime("%H:%M:%S"), serial, msg)
    print(line, flush=True)
    with open(os.path.join(OUT, "steps.log"), "a", encoding="utf-8") as f:
        f.write(line + "\n")


def tree(serial):
    """The accessibility tree, or None when the screen would not settle."""
    for _ in range(4):
        try:
            adb(serial, "shell", "uiautomator", "dump", "/sdcard/ccc-ui.xml", timeout=40)
            raw = adb(serial, "exec-out", "cat", "/sdcard/ccc-ui.xml", binary=True, timeout=20)
            if raw.strip().startswith(b"<?xml"):
                return ET.fromstring(raw)
        except (subprocess.TimeoutExpired, ET.ParseError):
            pass
        time.sleep(1)
    return None


def nodes(root):
    if root is None:
        return
    for n in root.iter("node"):
        label = "\n".join(x for x in (n.get("text", ""), n.get("content-desc", "")) if x)
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds", ""))
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        if x2 <= x1 or y2 <= y1:
            continue
        yield n, label, (x1, y1, x2, y2)


def bar(root):
    """The unlabelled buttons of the lowest row that has any, left to right."""
    plain = [box for n, label, box in nodes(root)
             if not label and n.get("clickable") == "true" and n.get("class", "").endswith("Button")]
    if not plain:
        return []
    lowest = max((b[1] + b[3]) // 2 for b in plain)
    return sorted(b for b in plain if abs((b[1] + b[3]) // 2 - lowest) <= 30)


def touchscreen(serial):
    """The touch screen as (device, max x, max y, names of what it reports)."""
    best = None
    block = None
    for line in adb(serial, "shell", "getevent", "-pl").splitlines() + ["add device"]:
        if line.startswith("add device"):
            if block and "ABS_MT_POSITION_X" in block["text"]:
                mx = re.search(r"ABS_MT_POSITION_X\s*:.*?max (\d+)", block["text"])
                my = re.search(r"ABS_MT_POSITION_Y\s*:.*?max (\d+)", block["text"])
                if mx and my:
                    found = (block["name"], block["dev"], int(mx.group(1)), int(my.group(1)), block["text"])
                    # several screens each have one; the first by name is the main screen
                    if best is None or found[0] < best[0]:
                        best = found
            m = re.search(r"(/dev/input/event\d+)", line)
            block = {"dev": m.group(1) if m else "", "name": "", "text": ""}
        elif block is not None:
            m = re.search(r'name:\s+"(.*)"', line)
            if m:
                # so that ..._2 sorts before ..._10
                block["name"] = re.sub(r"(\d+)$", lambda d: d.group(1).zfill(4), m.group(1))
            block["text"] += line + "\n"
    return best


def drag(serial, x1, y1, x2, y2, ms):
    ts = touchscreen(serial)
    if not ts:
        log(serial, "FAILED drag: no touch screen among the input devices")
        return 1
    name, dev, mx, my, text = ts
    size = re.search(r"(\d+)x(\d+)\s*$", adb(serial, "shell", "wm", "size").strip())
    w, h = int(size.group(1)), int(size.group(2))
    steps = 24
    cmds = []

    def send(kind, code, value):
        cmds.append("sendevent %s %d %d %d" % (dev, kind, code, value))

    def point(x, y):
        send(3, 53, round(x * mx / w))
        send(3, 54, round(y * my / h))

    if "ABS_MT_SLOT" in text:
        send(3, 47, 0)
    send(3, 57, 1)
    point(x1, y1)
    if "ABS_MT_TOUCH_MAJOR" in text:
        send(3, 48, 5)
    if "ABS_MT_PRESSURE" in text:
        send(3, 58, 50)
    if "BTN_TOUCH" in text:
        send(1, 330, 1)
    send(0, 0, 0)
    pause = "sleep %.3f" % (ms / 1000.0 / steps)
    for i in range(1, steps + 1):
        cmds.append(pause)
        point(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps)
        send(0, 0, 0)
    cmds.append("sleep 0.15")
    send(3, 57, 4294967295)
    if "BTN_TOUCH" in text:
        send(1, 330, 0)
    send(0, 0, 0)
    adb(serial, "shell", "; ".join(cmds), timeout=60)
    log(serial, "drag %d,%d -> %d,%d on %s (%s)" % (x1, y1, x2, y2, dev, name))
    return 0


def find(root, regex, skip=None):
    """The smallest element whose label matches."""
    best = None
    for n, label, box in nodes(root):
        if not label or not re.search(regex, label):
            continue
        if skip and re.search(skip, label):
            continue
        area = (box[2] - box[0]) * (box[3] - box[1])
        if best is None or area < best[0]:
            best = (area, n, label, box)
    return best


_counter = [0]


def shot(serial, name):
    _counter[0] += 1
    base = os.path.join(OUT, "%s-%s-%s" % (time.strftime("%H%M%S"), serial.replace("emulator-", "e"), name))
    try:
        png = adb(serial, "exec-out", "screencap", "-p", binary=True, timeout=30)
        with open(base + ".png", "wb") as f:
            f.write(png)
    except subprocess.TimeoutExpired:
        pass
    root = tree(serial)
    with open(base + ".txt", "w", encoding="utf-8") as f:
        for n, label, box in nodes(root):
            kind = n.get("class", "").split(".")[-1]
            if label or kind in ("EditText", "Switch", "CheckBox"):
                f.write("%s %s %s%s\n" % (box, n.get("class", "").split(".")[-1], label.replace("\n", " | "),
                                            " [checked]" if n.get("checked") == "true" else ""))
        for box in bar(root):
            f.write("%s bar button\n" % (box,))
    return root


def wait(serial, regex, seconds, skip=None, want=True):
    end = time.time() + seconds
    while True:
        hit = find(tree(serial), regex, skip)
        if bool(hit) == want:
            return hit if want else True
        if time.time() > end:
            return None
        time.sleep(1)


def main():
    args = sys.argv[1:]
    skip = None
    if "--not" in args:
        i = args.index("--not")
        skip = args[i + 1]
        del args[i:i + 2]
    if len(args) < 2:
        print(__doc__)
        return 2
    serial, cmd, rest = args[0], args[1], args[2:]
    if cmd == "shot":
        shot(serial, rest[0])
        return 0
    if cmd == "texts":
        for _, label, _ in nodes(tree(serial)):
            if label:
                print(label.replace("\n", " | "))
        return 0
    if cmd == "checked":
        on = [n for n, _, _ in nodes(tree(serial)) if n.get("class", "").endswith("Switch") and n.get("checked") == "true"]
        return 0 if on else 1
    if cmd == "tapbar":
        buttons = bar(tree(serial))
        which = int(rest[0])
        if which >= len(buttons):
            log(serial, "FAILED tapbar %d: %d buttons in the bar" % (which, len(buttons)))
            shot(serial, "failed-tapbar")
            return 1
        x1, y1, x2, y2 = buttons[which]
        adb(serial, "shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))
        log(serial, "tap bar button %d of %d" % (which, len(buttons)))
        time.sleep(1)
        return 0
    if cmd == "drag":
        x1, y1, x2, y2 = (int(v) for v in rest[:4])
        return drag(serial, x1, y1, x2, y2, int(rest[4]) if len(rest) > 4 else 500)
    if cmd == "tapany":
        root = tree(serial)
        for regex in rest:
            hit = find(root, regex, skip)
            if hit:
                _, _, label, (x1, y1, x2, y2) = hit
                adb(serial, "shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))
                log(serial, "tap %r -> %r" % (regex, label.replace("\n", " | ")[:80]))
                time.sleep(1)
                return 0
        return 1
    if cmd == "has":
        return 0 if find(tree(serial), rest[0], skip) else 1
    if cmd in ("wait", "tap", "gone"):
        seconds = float(rest[1]) if len(rest) > 1 else 30
        hit = wait(serial, rest[0], seconds, skip, want=cmd != "gone")
        if not hit:
            log(serial, "FAILED %s %r after %ds" % (cmd, rest[0], seconds))
            shot(serial, "failed-" + cmd)
            return 1
        if cmd == "tap":
            _, _, label, (x1, y1, x2, y2) = hit
            adb(serial, "shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))
            log(serial, "tap %r -> %r" % (rest[0], label.replace("\n", " | ")[:80]))
            time.sleep(1)
        else:
            log(serial, "%s %r ok" % (cmd, rest[0]))
        return 0
    if cmd == "type":
        which, text = rest[0], rest[1]
        fields = [(label, box) for n, label, box in nodes(tree(serial)) if n.get("class", "").endswith("EditText")]
        if which.isdigit():
            chosen = fields[int(which):int(which) + 1]
        else:
            chosen = [f for f in fields if re.search(which, f[0])]
        if not chosen:
            log(serial, "FAILED type: no text field %r among %r" % (which, [f[0] for f in fields]))
            shot(serial, "failed-type")
            return 1
        x1, y1, x2, y2 = chosen[0][1]
        adb(serial, "shell", "input", "tap", str((x1 + x2) // 2), str((y1 + y2) // 2))
        time.sleep(1)
        adb(serial, "shell", "input", "text", text)
        log(serial, "typed into field %r" % which)
        time.sleep(1)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
