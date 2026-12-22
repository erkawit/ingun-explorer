"""Finds something on the emulator's screen by its text and taps it.

tap.py TEXT, tap.py --hold TEXT, or tap.py --drag TEXT ONTO_TEXT
"""
import re
import subprocess
import sys
import time


def adb(*a):
    return subprocess.run(["adb", *a], capture_output=True, text=True).stdout


def find(want):
    """The middle of the first thing whose text contains `want`."""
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
                return str((l + r) // 2), str((t + b) // 2)
        time.sleep(1)
    labels = re.findall(r'(?:text|content-desc)="([^"]+)"', seen)
    sys.exit(f"Not on the screen: {want}\nThere is: {labels}")


how, *names = sys.argv[1:] if sys.argv[1].startswith("--") else ["", *sys.argv[1:]]
at = [xy for n in names for xy in find(n)]
if how == "--drag":
    adb("shell", "input", "draganddrop", *at, "1500")
elif how == "--hold":
    adb("shell", "input", "swipe", *at, *at, "900")
else:
    adb("shell", "input", "tap", *at)
time.sleep(2)
