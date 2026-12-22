"""Finds something on the emulator's screen by its text and taps it.

tap.py [--hold] TEXT
"""
import re
import subprocess
import sys
import time


def adb(*a):
    return subprocess.run(["adb", *a], capture_output=True, text=True).stdout


hold = "--hold" in sys.argv
want = [a for a in sys.argv[1:] if a != "--hold"][0]
seen = ""
# The first reading only wakes the app's accessibility tree.
for _ in range(8):
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    seen = adb("exec-out", "cat", "/sdcard/ui.xml")
    for node in re.findall(r"<node[^>]*>", seen):
        text = " ".join(re.findall(r'(?:text|content-desc)="([^"]*)"', node))
        box = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node)
        if want in text and box:
            l, t, r, b = map(int, box.groups())
            x, y = str((l + r) // 2), str((t + b) // 2)
            if hold:
                adb("shell", "input", "swipe", x, y, x, y, "900")
            else:
                adb("shell", "input", "tap", x, y)
            time.sleep(2)
            sys.exit()
    time.sleep(1)
labels = [t for t in re.findall(r'(?:text|content-desc)="([^"]+)"', seen)]
sys.exit(f"Not on the screen: {want}\nThere is: {labels}")
