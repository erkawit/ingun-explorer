{
const $ = id => document.getElementById(id), root = document.documentElement, R = window.RELEASE;
if (!R.published) for (const p of [R.windows, R.mac, R.android]) p.url = p.portable = p.pkg = "";
const EN = {
  skip:"Skip to content", n0:"Tour", m1:"See what IngUn Explorer can do for you", m2:"App screenshots with sample files, on mock-ups of each device", m3:"Coming later", m4:"Coming later", n1:"Rename", n2:"Transfer", n3:"Download", n4:"User guide", n5:"User guide", n7:"Community board", n8:"Community board",
  h1:"Both sides of every move, on one screen",
  sub:"IngUn Explorer is a file manager for Windows, Mac and Android. Open two folders side by side and drag files straight across.",
  ws:"My work", s1:"Tabs", s2:"Connections", s3:"Search files", c1:"Home NAS", c2:"Office FTP", q1:"3 selected, 12.7 MB", q2:"5 items",
  dev:"The app is built. The first release is being prepared for download.",
  t1:"Nan trip photos  |  NAS", t2:"Client work", t3:"Documents", p1:"Nan trip photos", p2:"NAS / Backup", p3:"Camera", p4:"Downloads",
  cap:"Mock-up of the app with sample file names. Switch dark and light at the top right",
  r1:"Rename the whole batch at once, and undo it if you slip", r2:"Set one name pattern, check the new names before you commit, then undo or redo. Try it here on sample files.",
  r3:"Name pattern, with # for the number", r4:"Rename", r5:"Undo", r6:"Redo",
  x1:"Use a NAS or server like a folder on your device", x2:"Connect over SMB, FTP or FTPS and open it as another pane beside your local files. Each connection has its own port, proxy, and the option to go through a VPN you are already connected to.", x3:"IP Transfer sends files directly between two devices with a pairing code, encrypted on the way. Both devices need version 1.2.0 or newer.",
  cs1:"Send files to a device nearby, no internet needed", cs2:"CloudShare finds the devices around you. Choose one, and the other side accepts. No pairing, no address to type, and no shared Wi-Fi needed.", cs3:"Files travel over Wi-Fi, encrypted. Both devices need IngUn Explorer open with CloudShare on. For a computer without Bluetooth, type an 8-digit code from an Android phone instead.", cs4:"Choose a device", cs5:"Check that the numbers match, then accept",
  ns1:"See what is on your network", ns2:"One scan shows each device’s name, IP, maker and services. Give devices names of your own, then open their shared files or send with CloudShare right from the table.", ns3:"Android does not show MAC addresses or makers, because the system does not let apps read them.",
  h1x:"Send files to anyone from one menu", h2x:"Right-click or open the preview pane, then choose Line, Telegram, email or another app. Send several files at once, or pack them into a ZIP first.", h3x:"Telegram and email can remember your account for next time. For Line on a computer, the app copies the files and you paste them into the chat.",
  u1:"Make a USB drive that installs Windows or Linux", u2:"Choose an .iso file and a USB drive, and the app writes it ready to start a computer. It works on Windows, Mac and Android. Windows and Mac can also burn files to CD and DVD.", u3:"Writing erases everything on the drive, so the app offers only external drives and always asks you to confirm. A Windows USB drive is for computers that start with UEFI.",
  z1:"Unpack archives on your phone, no extra app", z2:"On Android, tap a ZIP, RAR or 7z file to see what is inside, then unpack it. Archives with a password or in several parts work too.", z3:"In a folder of mixed files, show one type at a time, such as only PDF or XLSX. This works on every system.",
  d2:"On version 1.3.1 or older, download from this page and install over it one last time. From 1.4.0, the app tells you about new versions and updates itself.",
  l1:"Make it comfortable for your eyes", l2:"Pick dark or light, enlarge the text or make it bold. Menus come in 12 languages, following your device or chosen in the app.",
  l3:"Text size", l4:"Bold", g1:"The real app on Windows and Android", g2:"Windows: two panes with the preview pane", g3:"Android: two panes, one above the other", w3:"Portable version, no installation (.zip)",
  f3:"SMB, FTP, FTPS, IP Transfer, proxies and batch rename were tested on Linux with the same code that runs on every system. SMB works up to version 2.1.", f1:"What this version does", f2:"Feature",
  d1:"Download IngUn Explorer", w1:"Download the file and open it", w2:"If a blue warning appears, see how to open it the first time",
  k0:"Installer package (.pkg)", k1:"Open the .dmg file, then double-click the IngUn icon", k2:"If your Mac blocks it, see how to open it the first time",
  a1:"Download the APK and tap to open it", a2:"If asked, allow your browser to install apps. You can turn this off again afterwards", dn:"One coffee buys this project a little more time...", db:"Donate with Buy Me a Coffee", 
  n6:"Security", n9:"Privacy policy", v0:"Your files stay in your hands", v0b:"IngUn Explorer runs on your own device. This is what it does and does not do with your data.", v6:"Good to know first", v6b:"Plain FTP does not encrypt files or passwords on the way, and SMB does not encrypt files. Use them on a network you trust, or choose FTPS if your server supports it.", v7:"SHA-256 values for this version", v8:"Read the source code", o0:"If your computer warns you the first time", o1:"The warning appears because the installer does not have a publisher certificate from Microsoft or Apple yet. It does not mean a virus was found. Only open files you downloaded from this page.", o2:"Open the downloaded file once. When your Mac says it cannot be opened, press Done", o3:"Press the button below to open Privacy & Security. If your browser asks, allow it", o4:"Under Security, press Open Anyway. Scroll down if you do not see it. That button stays for about an hour after you try to open the file", o5:"Enter your Mac password, then open the app", o6:"Open Privacy & Security", o7:"This button works when you view this page on a Mac", o8:"If the button does nothing, open the Apple menu, choose System Settings, then Privacy & Security. On macOS 12, choose System Preferences, Security & Privacy, then General.", o9:"Open the installer. If a blue window says Windows protected your PC, press More info", o10:"Check that the file name is IngUn-Explorer-Setup.exe, then press Run anyway", o11:"Follow the installer to the end", o12:"The windows shown are drawings. The real text can differ by system version and language.", v1:"No account, no tracking", v1b:"The app has no sign-up and never sends us your activity or file names. It asks GitHub whether there is a new version, which you can switch off in the settings.", v2:"Files go only where you send them", v2b:"The app connects to the NAS, servers and devices you add, and hands files to Line, Telegram or email only when you press share. While IP Transfer is sharing or CloudShare is on, devices nearby can see this device’s name.", v3:"Passwords are encrypted on your device", v3b:"Passwords for connections and saved accounts use your system’s own protection: DPAPI on Windows, Keychain on Mac and Keystore on Android.", v4:"You choose what to share and accept", v4b:"CloudShare takes files only when you accept them, and you can stop other devices from finding yours. IP Transfer opens only the folder you pick, asks for a pairing code, and allows downloads only until you change that.", v9:"Protected on the way and before opening", v9b:"CloudShare and IP Transfer encrypt files between the two devices. SMB with a name and password is signed, so files cannot be changed on the way, unless you allow old servers. Files from other devices are marked so Windows and macOS check them before they open.", v5:"Open to checking", v5b:"The source code is public on GitHub, and every download has a SHA-256 value to compare. When you update inside the app, it checks this value before installing.",
  src:"Source code on GitHub", top:"Back to top"
};
const nodes = [...document.querySelectorAll("[data-i]")], TH = {};
nodes.forEach(n => TH[n.dataset.i] = n.textContent);
const store = (k, v) => { try { if (v === undefined) return localStorage[k]; localStorage[k] = v } catch {} };
let lang = store("lang") || (/^th/i.test(navigator.language) ? "th" : "en");
const L = (th, en) => lang === "th" ? th : en;

const icon = (k, c = "k-" + k) => {
  const s = document.createElementNS("http://www.w3.org/2000/svg", "svg"), u = document.createElementNS("http://www.w3.org/2000/svg", "use");
  s.setAttribute("class", "i " + c); s.setAttribute("aria-hidden", "true"); u.setAttribute("href", "#i-" + k); s.append(u); return s;
};
const rows = (id, list) => $(id).replaceChildren(...list.map(([kind, th, en, size, on]) => {
  const r = document.createElement("div"); r.className = "row" + (on ? " on" : "");
  const i = icon(kind), s = document.createElement("span"), m = document.createElement("small"); s.textContent = L(th, en); m.textContent = size; r.append(i, s, m); return r;
}));

const files = ["IMG_2041.jpg", "IMG_2042.jpg", "IMG_2043.jpg", "IMG_2050.png"];
let past = [], now = files, future = [];
const ext = f => f.slice(f.lastIndexOf("."));
const plan = () => {
  let p = $("pat").value.replace(/[\\/:*?"<>|]/g, "").trim(); if (!p) return now;
  if (!p.includes("#")) p += "-#";
  return now.map((f, i) => p.replace(/#+/, m => String(i + 1).padStart(m.length, "0")) + ext(f));
};
const draw = () => {
  const next = plan(), same = next.every((f, i) => f === now[i]);
  $("names").replaceChildren(...now.map((f, i) => {
    const li = document.createElement("li");
    [[f, ""], [same ? "" : "→", ""], [same ? "" : next[i], "new"]].forEach(([t, c]) => { const s = document.createElement("span"); s.textContent = t; s.className = c; li.append(s) });
    return li;
  }));
  $("go").disabled = same; $("undo").disabled = !past.length; $("redo").disabled = !future.length;
};
$("pat").oninput = draw;
$("go").onclick = () => { past.push(now); now = plan(); future = []; draw() };
$("undo").onclick = () => { future.push(now); now = past.pop(); draw() };
$("redo").onclick = () => { past.push(now); now = future.pop(); draw() };
$("fs").oninput = e => $("view").style.setProperty("--fs", e.target.value + "px");
$("fw").onchange = e => $("view").style.setProperty("--fw", e.target.checked ? 700 : 400);

const button = (box, key, label) => {
  const p = R[key], el = document.createElement(p.url ? "a" : "p");
  if (p.url) { el.href = p.url; el.className = "btn"; el.append(icon("down", ""), label) } else { el.className = "wait"; el.append(icon("clock", ""), L("กำลังเตรียมไฟล์ให้ดาวน์โหลด", "The download is being prepared")) }
  $(box).append(el);
};
const isDark = () => root.dataset.theme ? root.dataset.theme === "dark" : matchMedia("(prefers-color-scheme:dark)").matches;
const themeLabel = () => {
  const d = isDark(); $("theme").setAttribute("aria-label", L("โทนสี", "Colour theme"));
  document.querySelectorAll("#theme button").forEach(b => { const k = b.dataset.t === "dark"; b.setAttribute("aria-pressed", k === d); b.title = k ? L("โทนมืด", "Dark") : L("โทนสว่าง", "Light"); b.setAttribute("aria-label", b.title) });
};

// [image, Thai tab, English tab, Thai title, English title, Thai text, English text, [[label th, label en, value th, value en]...]]
const TOUR = [
  ["1-two-panes", "สองแผง", "Two panes", "ย้ายไฟล์โดยเห็นทั้งสองฝั่ง", "Move files with both sides in view", "เลือกหลายไฟล์จากแผงหนึ่ง แล้วลากหรือกดปุ่มส่งไปอีกแผง แท็บแนวตั้งทางซ้ายเก็บโฟลเดอร์ที่ใช้บ่อยไว้ให้สลับได้ทันที", "Select files in one pane, then drag them or press a key to send them to the other. Vertical tabs on the left keep your working folders one click away.", [["เปิดสองแผง", "Open two panes", "Ctrl+D"], ["คัดลอกไปอีกแผง", "Copy to the other pane", "F5"], ["ย้ายไปอีกแผง", "Move to the other pane", "F6"]]],
  ["2-search", "ค้นหา", "Search", "พิมพ์ชื่อ แล้วเจอไฟล์ทันที", "Type a name and find the file", "ค้นได้ทั้งเครื่องหรือเฉพาะโฟลเดอร์นี้ ใส่หลายคำ หรือใช้ *.pdf เพื่อหาตามชนิดไฟล์", "Search the whole device or just this folder. Use several words, or *.pdf to find one kind of file.", [["เปิดช่องค้นหา", "Open search", "Ctrl+F"], ["หาตามชนิดไฟล์", "Find by type", "*.pdf"]]],
  ["3-preview", "ดูตัวอย่าง", "Preview", "ดูภาพและข้อความโดยไม่ต้องเปิดแอพอื่น", "See images and text without another app", "เลือกไฟล์แล้วดูเนื้อหาในแผงด้านข้าง หรือกด Space เพื่อดูแบบเต็มตา", "Select a file to see it in the side pane, or press Space for a larger quick look.", [["ดูด่วน", "Quick look", "Space"], ["แผงดูตัวอย่าง", "Preview pane", "Alt+P"]]],
  ["4-batch-rename", "เปลี่ยนชื่อชุด", "Batch rename", "ตั้งชื่อใหม่ให้ทั้งชุด โดยเห็นผลก่อน", "Rename a whole set and see the result first", "ใช้เลขลำดับ วันที่ หรือค้นหาแล้วแทนที่ ชื่อเดิมกับชื่อใหม่แสดงคู่กันก่อนกดยืนยัน", "Use counters, dates, or find and replace. Old and new names appear side by side before you confirm.", [["เปลี่ยนชื่อ", "Rename", "F2"], ["ยกเลิก", "Undo", "Ctrl+Z"], ["ทำซ้ำ", "Redo", "Ctrl+Y"]]],
  ["5-server", "NAS และ FTP", "NAS and FTP", "เปิดเซิร์ฟเวอร์ไว้ข้างไฟล์ในเครื่อง", "Keep a server open beside your own files", "เพิ่มการเชื่อมต่อ SMB, FTP หรือ FTPS ครั้งเดียว แล้วเปิดจากแถบข้างได้ทุกครั้ง กำหนดพอร์ตและพร็อกซีแยกแต่ละแห่ง", "Add an SMB, FTP or FTPS connection once and open it from the sidebar. Each one has its own port and proxy.", [["รองรับ", "Works with", "SMB 2.1, FTP, FTPS"], ["พร็อกซี", "Proxy", "SOCKS5, HTTP"]]],
  ["6-transfer", "โอนไฟล์", "Transfers", "ส่งไฟล์จำนวนมาก แล้วทำงานอื่นต่อ", "Send a large batch and carry on working", "การโอนทำงานแยกจากหน้าจอ และดูความคืบหน้าได้ในรายการเดียว ถ้าเครือข่ายหลุดกลางทาง FTP จะส่งต่อจากจุดเดิม ส่วน SMB จะเริ่มไฟล์นั้นใหม่", "Transfers run apart from the interface, with progress in one list. If the network drops, FTP carries on where it stopped; SMB restarts that file.", [["ช่องทาง", "Routes", "SMB, FTP, IP Transfer"]]],
  ["7-settings", "ตั้งค่า", "Settings", "ปรับหน้าตาให้เข้ากับสายตาคุณ", "Set it up for your own eyes", "เลือกโทนมืด สว่าง หรือตามระบบ ปรับขนาดตัวอักษร ทำตัวหนา และเปลี่ยนภาษาเมนู", "Choose dark, light or the system theme, change the text size, turn on bold, and switch the menu language.", [["ขนาดตัวอักษร", "Text size", "80–160%"], ["ภาษา", "Languages", "12"]]]
];
// Android has no keyboard shortcuts and stacks its panes, so some scenes read differently there.
const PHONE = {
  "1-two-panes": ["แผงบนกับแผงล่างเปิดคนละโฟลเดอร์ แตะค้างเพื่อเลือกไฟล์ แล้วคัดลอกหรือย้ายไปอีกแผง", "The top and bottom panes each hold a folder. Press and hold to select files, then copy or move them across."],
  "3-preview": ["แตะค้างเพื่อเลือกไฟล์ แล้วกดปุ่มดูด่วนเพื่อดูภาพหรือข้อความ", "Press and hold to select a file, then use the quick look button to see the image or text."]
};
const DEVICES = [["mac", "Mac", "Mac", "Mac"], ["windows", "Windows", "Windows", "Windows"], ["android", "มือถือ แท็บเล็ต", "Phone, tablet", "Android"]];
let scene = 0, device = 0;
const shots = (box, i) => {
  const s = box.dataset.s, [img, , , t1, t2] = TOUR[i], dir = s === "mac" ? "" : s + "/", name = DEVICES.find(d => d[0] === s)[3];
  box.replaceChildren(...["lt", "dk"].map(c => { const m = new Image(...{ mac: [1600, 1000], windows: [1600, 964], android: [824, 1830] }[s]); m.className = c; m.loading = "lazy"; m.alt = box.hasAttribute("data-back") ? "" : name + ": " + L(t1, t2); m.src = `img/tour/${dir}${img}-${c === "lt" ? "light" : "dark"}.webp`; return m }));
};
const about = () => {
  const [img, , , t1, t2, p1, p2, keys] = TOUR[scene], d = DEVICES[device][0], p = d === "android" && PHONE[img] || [p1, p2];
  $("tt").textContent = L(t1, t2); $("tp").textContent = L(...p);
  const isKey = v => /^(Ctrl\+|Alt\+|F\d|Space)/.test(v);
  $("tk").replaceChildren(...keys.filter(k => d !== "android" || !isKey(k[2])).map(([a, b, v]) => { const r = document.createElement("div"), x = document.createElement("dt"), y = document.createElement("dd"); x.textContent = L(a, b); y.textContent = d === "mac" ? v.replace("Ctrl+", "⌘").replace("Alt+", "⌥") : v; r.append(x, y); return r }));
  [...$("devs").children].forEach((b, n) => b.setAttribute("aria-pressed", n === device));
  $("prev").disabled = !device; $("next").disabled = device === DEVICES.length - 1;
};
const show = (i, focus) => {
  scene = i;
  [...$("tabs").children].forEach((b, n) => { b.setAttribute("aria-selected", n === i); b.tabIndex = n === i ? 0 : -1; if (n === i && focus) { b.focus({ preventScroll: true }); $("tabs").scrollTo({ left: b.offsetLeft - $("tabs").offsetLeft - ($("tabs").clientWidth - b.offsetWidth) / 2, behavior: "smooth" }) } });
  $("track").setAttribute("aria-labelledby", "tab" + i);
  document.querySelectorAll("#track .shot").forEach(b => shots(b, i));
  about();
};
const slide = n => { device = Math.max(0, Math.min(DEVICES.length - 1, n)); $("track").scrollTo({ left: device * $("track").clientWidth, behavior: matchMedia("(prefers-reduced-motion:reduce)").matches ? "auto" : "smooth" }); about() };
$("prev").onclick = () => slide(device - 1);
$("next").onclick = () => slide(device + 1);
let settle;
$("track").onscroll = () => { clearTimeout(settle); settle = setTimeout(() => { const n = Math.round($("track").scrollLeft / $("track").clientWidth); if (n !== device) { device = n; about() } }, 120) };
addEventListener("resize", () => $("track").scrollTo({ left: device * $("track").clientWidth, behavior: "instant" }));
$("tabs").onkeydown = e => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (d) { e.preventDefault(); show((scene + d + TOUR.length) % TOUR.length, true) } };

const PATTERN = { th: "ทริปน่าน-##", en: "nan-trip-##" };
const render = () => {
  if (Object.values(PATTERN).includes($("pat").value)) $("pat").value = PATTERN[lang];
  root.lang = lang; nodes.forEach(n => n.textContent = L(TH, EN)[n.dataset.i]);
  $("lang").textContent = L("English", "ไทย"); $("lang").lang = L("en", "th"); themeLabel();
  rows("a", [["folder","ดอยเสมอดาว","Doi Samer Dao","128"],["folder","วัดภูมินทร์","Wat Phumin","64"],["image","ทริปน่าน-01.jpg","nan-trip-01.jpg","4.2 MB",1],["image","ทริปน่าน-02.jpg","nan-trip-02.jpg","3.9 MB",1],["image","ทริปน่าน-03.jpg","nan-trip-03.jpg","4.6 MB",1],["movie","ถนนลอยฟ้า.mp4","sky-road.mp4","812 MB"],["text","แผนเดินทาง.txt","itinerary.txt","3 KB"]]);
  rows("b", [["folder","2568","2025","41"],["folder","2569","2026","37"],["image","ทริปน่าน-01.jpg","nan-trip-01.jpg","4.2 MB"],["image","ทริปน่าน-02.jpg","nan-trip-02.jpg","3.9 MB"],["movie","งานแต่ง.mp4","wedding.mp4","2.1 GB"]]);
  rows("c", [["image","IMG_2050.jpg","IMG_2050.jpg","",1],["image","IMG_2051.jpg","IMG_2051.jpg",""],["movie","VID_0412.mp4","VID_0412.mp4",""]]);
  rows("d", [["folder","เอกสาร","Documents",""],["pdf","ใบเสร็จ.pdf","receipt.pdf",""],["image","แผนที่.png","map.png",""]]);
  rows("view", [["folder","งานลูกค้า","Client work","18"],["pdf","ใบเสนอราคา.pdf","quotation.pdf","240 KB",1],["image","โลโก้.png","logo.png","96 KB"]]);
  $("conns").replaceChildren(...[["server", "SMB", L("NAS ที่บ้าน", "Home NAS"), "192.168.1.20", "445"], ["server", "FTP", L("FTP สำนักงาน", "Office FTP"), "ftp.example.com", "2121"], ["wifi", "IP", "IP Transfer", "192.168.1.35", "42042"]].map(([k, p, n, host, port]) => {
    const r = document.createElement("div"); r.className = "conn"; r.append(icon(k, "ac"));
    [["b", n], ["small", host], ["span", p], ["span", L("พอร์ต ", "Port ") + port]].forEach(([t, x]) => { const e = document.createElement(t); e.textContent = x; r.append(e) }); return r;
  }));
  $("lan").replaceChildren(...[["server", L("NAS ที่บ้าน", "Home NAS"), "192.168.1.20", "Synology", L("ไฟล์ที่แชร์", "Shared files")], ["split", L("คอมห้องทำงาน", "Study PC"), "192.168.1.34", "Dell", "CloudShare"], ["wifi", L("เราเตอร์", "Router"), "192.168.1.1", "TP-Link", L("หน้าเว็บ", "Web page")]].map(([k, n, host, maker, does]) => {
    const r = document.createElement("div"); r.className = "conn"; r.append(icon(k, "ac"));
    [["b", n], ["small", host + " · " + maker], ["span", does]].forEach(([t, x]) => { const e = document.createElement(t); e.textContent = x; r.append(e) }); return r;
  }));
  $("dev").hidden = !!(R.windows.url || R.mac.url || R.android.url);
  ["herodl","dw","dm","da"].forEach(i => $(i).replaceChildren());
  if (R.windows.url || R.mac.url || R.android.url) {
    if (R.windows.url) button("herodl", "windows", L("ดาวน์โหลดสำหรับ Windows", "Download for Windows"));
    if (R.mac.url) button("herodl", "mac", L("ดาวน์โหลดสำหรับ Mac", "Download for Mac"));
    if (R.android.url) button("herodl", "android", L("ดาวน์โหลดสำหรับ Android", "Download for Android"));
  } else button("herodl", "windows");
  button("dw", "windows", L("ดาวน์โหลดสำหรับ Windows", "Download for Windows")); button("dm", "mac", L("ดาวน์โหลดสำหรับ Mac", "Download for Mac")); button("da", "android", L("ดาวน์โหลดสำหรับ Android", "Download for Android"));
  const meta = p => [R.published && L("รุ่น ", "Version ") + (p.version || R.version), p.size, p.requires].filter(Boolean).join(", ") + (p.version ? L(` (รุ่น ${R.version} กำลังตามมา)`, ` (${R.version} is on its way)`) : "");
  $("mw").textContent = meta(R.windows); $("mm").textContent = meta(R.mac); $("ma").textContent = meta(R.android);
  $("zip").hidden = !R.windows.portable; if (R.windows.portable) $("zip").firstElementChild.href = R.windows.portable;
  $("pkg").hidden = !R.mac.pkg; if (R.mac.pkg) $("pkg").firstElementChild.href = R.mac.pkg;
  $("sums").href = R.sums; $("sums").hidden = !R.published; $("code").href = R.repo;
  const onMac = /^Mac/.test(navigator.platform) && !navigator.maxTouchPoints; // iPads also report a Mac
  $("macnote").hidden = onMac; if (!onMac) { $("macset").removeAttribute("href"); $("macset").setAttribute("aria-disabled", "true") }
  $("features").hidden = !R.features.length;
  $("feat").replaceChildren(...R.features.map(([th, en, w, m, a]) => {
    const tr = document.createElement("tr"), c = (t, k) => { const td = document.createElement("td"); td.textContent = t; td.className = k || ""; tr.append(td) };
    c(L(th, en)); [w, m, a].forEach(v => c(v ? v === "untested" ? L("รอทดสอบบนเครื่องจริง", "Awaiting tests on real devices") : L("มี", "Yes") : L("ไม่มี", "No"), v === true ? "y" : "n")); return tr;
  }));
  if (R.repo) { $("src").href = R.repo; $("src").hidden = false }
  $("tabs").replaceChildren(...TOUR.map((s, i) => { const b = document.createElement("button"); b.type = "button"; b.id = "tab" + i; b.setAttribute("role", "tab"); b.setAttribute("aria-controls", "track"); b.textContent = L(s[1], s[2]); b.onclick = () => show(i, true); return b }));
  $("devs").replaceChildren(...DEVICES.map((d, i) => { const b = document.createElement("button"); b.type = "button"; b.textContent = L(d[1], d[2]); b.onclick = () => slide(i); return b }));
  $("devs").setAttribute("role", "group"); $("devs").setAttribute("aria-label", L("อุปกรณ์", "Device"));
  $("prev").setAttribute("aria-label", L("อุปกรณ์ก่อนหน้า", "Previous device")); $("next").setAttribute("aria-label", L("อุปกรณ์ถัดไป", "Next device"));
  show(scene);
  draw();
};
$("lang").onclick = () => { lang = L("en", "th"); store("lang", lang); render() };
document.querySelectorAll("#theme button").forEach(b => b.onclick = () => { root.dataset.theme = b.dataset.t; store("theme", b.dataset.t); themeLabel() });
matchMedia("(prefers-color-scheme:dark)").addEventListener("change", themeLabel);
render();
}
