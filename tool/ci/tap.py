"""Finds something on the emulator's screen by its text and taps it.

tap.py TEXT, tap.py --hold TEXT, or tap.py --drag TEXT ONTO_TEXT
tap.py --end TEXT taps near the right end of it, where a file has its menu.
tap.py --last TEXT taps the last place that has it.
tap.py --pin TEXT drags it to the left edge, which opens the sidebar, and drops it there.
tap.py --see TEXT only checks that it is there.
"""
import re
import subprocess
import sys
import time


def adb(*a):
    return subprocess.run(["adb", *a], capture_output=True, text=True).stdout


def find(want, last=False):
    """The middle of the first thing whose text contains `want`, and a spot near its right end."""
    seen = said = ""
    # The first reading only wakes the app's accessibility tree.
    for _ in range(8):
        said = adb("shell", "rm -f /sdcard/ui.xml; uiautomator dump /sdcard/ui.xml 2>&1")
        seen = adb("exec-out", "cat", "/sdcard/ui.xml") or seen
        nodes = re.findall(r"<node[^>]*>", seen)
        for node in reversed(nodes) if last else nodes:
            text = " ".join(re.findall(r'(?:text|content-desc)="([^"]*)"', node))
            box = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node)
            if want in text and box:
                l, t, r, b = map(int, box.groups())
                return str((l + r) // 2), str((t + b) // 2), str(r - 90)
        time.sleep(1)
    labels = re.findall(r'(?:text|content-desc)="([^"]+)"', seen)
    sys.exit(f"Not on the screen: {want}\nThere is: {labels}\nThe last reading said: {said}")


how, *names = sys.argv[1:] if sys.argv[1].startswith("--") else ["", *sys.argv[1:]]
at = [find(n, how == "--last") for n in names]
if how == "--see":
    sys.exit()
if how == "--end":
    adb("shell", "input", "tap", at[0][2], at[0][1])
elif how == "--drag":
    # Not `input draganddrop`: it moves before the app counts a long press.
    x1, y1, x2, y2 = map(int, at[0][:2] + at[1][:2])
    steps = [(x1 + (x2 - x1) * i // 5, y1 + (y2 - y1) * i // 5) for i in range(1, 6)]
    moves = "; ".join(f"input motionevent MOVE {x} {y}" for x, y in steps)
    adb("shell", f"input motionevent DOWN {x1} {y1}; sleep 1; {moves}; sleep 0.5; input motionevent UP {x2} {y2}")
elif how == "--pin":
    x, y = map(int, at[0][:2])
    adb("shell", f"input motionevent DOWN {x} {y}; sleep 1; input motionevent MOVE {x // 2} {y}; input motionevent MOVE 25 {y}; sleep 2; "
                 "input motionevent MOVE 200 500; input motionevent MOVE 300 300; sleep 1; screencap -p /sdcard/pin.png; input motionevent UP 300 300")
elif how == "--hold":
    adb("shell", "input", "swipe", *at[0][:2], *at[0][:2], "900")
else:
    adb("shell", "input", "tap", *at[0][:2])
time.sleep(2)
