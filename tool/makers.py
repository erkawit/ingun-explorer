"""Builds assets/makers.gz, which tells a device's maker from its MAC address.

    npm pack oui-data && tar xf oui-data-*.tgz
    python3 tool/makers.py package/index.json

The list is the public IEEE registry, as packed by oui-data (BSD-2-Clause, see
assets/makers.LICENSE). Each line is a name, a tab, and its six-digit prefixes.
"""
import gzip
import json
import re
import sys

# Names people know, for makers registered under something longer.
KNOWN = {
    "apple": "Apple", "huawei": "Huawei", "cisco": "Cisco", "samsung": "Samsung", "intel corp": "Intel", "zte": "ZTE",
    "xiaomi": "Xiaomi", "beijing xiaomi": "Xiaomi", "guangdong oppo": "OPPO", "vivo mobile": "vivo", "oneplus": "OnePlus",
    "realme": "realme", "hewlett packard enterprise": "HPE", "hewlett packard": "HP", "hp inc": "HP", "dell": "Dell",
    "tp-link": "TP-Link", "tp link": "TP-Link", "d-link": "D-Link", "amazon tech": "Amazon", "google": "Google",
    "microsoft": "Microsoft", "asustek": "ASUS", "lg electronics": "LG", "sony": "Sony", "nintendo": "Nintendo",
    "synology": "Synology", "qnap": "QNAP", "raspberry pi": "Raspberry Pi", "espressif": "Espressif", "ubiquiti": "Ubiquiti",
    "netgear": "NETGEAR", "seiko epson": "Epson", "canon inc": "Canon", "brother industries": "Brother", "lenovo": "Lenovo",
    "micro-star": "MSI", "giga-byte": "GIGABYTE", "hon hai": "Foxconn", "vmware": "VMware", "hangzhou hikvision": "Hikvision",
    "zhejiang dahua": "Dahua", "tuya": "Tuya", "realtek": "Realtek", "fiberhome": "FiberHome", "routerboard": "MikroTik",
}
TAIL = re.compile(
    r"[\s,.]*\b(incorporated|inc|corporation|corporate|corp|company|co|limited|ltd|llc|gmbh|ag|kg|s\.?a\.?s|s\.?a|s\.?r\.?l|b\.?v|a/s|ab|oy|pty|pte|plc|kk|k\.k)\b[\s.,)]*$", re.I)


def tidy(name):
    name = re.sub(r"[\x00-\x1f]", " ", name).strip()
    low = name.lower()
    for start, known in KNOWN.items():
        if low.startswith(start):
            return known
    while (shorter := TAIL.sub("", name)) and shorter != name:
        name = shorter
    return name.strip(" ,.")[:40]


makers = {}
for prefix, text in json.load(open(sys.argv[1], encoding="utf-8")).items():
    name = tidy(text.split("\n")[0])
    # These hold smaller blocks of many makers, or hide the name.
    if len(prefix) == 6 and name and name not in ("IEEE Registration Authority", "Private"):
        makers.setdefault(name, []).append(prefix.upper())
lines = [f"{n}\t{''.join(sorted(p))}" for n, p in sorted(makers.items())]
with open("assets/makers.gz", "wb") as f:
    f.write(gzip.compress("\n".join(lines).encode(), 9, mtime=0))
print(len(lines), "makers")
