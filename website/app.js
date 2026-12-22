{
const $ = id => document.getElementById(id), root = document.documentElement, R = window.RELEASE;
if (!R.published) for (const p of [R.windows, R.android]) p.url = p.portable = "";
const EN = {
  skip:"Skip to content", n1:"Rename", n2:"Transfer", n3:"Download",
  h1:"Both sides of every move, on one screen",
  sub:"IngUn Explorer is a file manager for Windows and Android. Open two folders side by side and drag files straight across.",
  ws:"My work", s1:"Tabs", s2:"Connections", s3:"Search files", c1:"Home NAS", c2:"Office FTP", q1:"3 selected, 12.7 MB", q2:"5 items",
  dev:"The app is built. The first release is being prepared for download.",
  t1:"Nan trip photos  |  NAS", t2:"Client work", t3:"Documents", p1:"Nan trip photos", p2:"NAS / Backup", p3:"Camera", p4:"Downloads",
  cap:"Mock-up of the app with sample file names. Switch dark and light at the top right",
  r1:"Rename the whole batch at once, and undo it if you slip", r2:"Set one name pattern, check the new names before you commit, then undo or redo. Try it here on sample files.",
  r3:"Name pattern, with # for the number", r4:"Rename", r5:"Undo", r6:"Redo",
  x1:"Use a NAS or server like a folder on your device", x2:"Connect over SMB, FTP or FTPS and open it as another pane beside your local files. Each connection has its own port, proxy, and the option to go through a VPN you are already connected to.", x3:"IP Transfer sends files directly between two devices with a pairing code. Files are not encrypted on the way, so use a network you trust.",
  l1:"Make it comfortable for your eyes", l2:"Pick dark or light, enlarge the text or make it bold. Menus come in 12 languages, following your device or chosen in the app.",
  l3:"Text size", l4:"Bold", g1:"The real app on Windows and Android", g2:"Windows: two panes with the preview pane", g3:"Android: two panes, one above the other", w3:"Portable version, no installation (.zip)",
  f3:"SMB, FTP, FTPS, IP Transfer, proxies and batch rename were tested on Linux with the same code that runs on Windows and Android. SMB works up to version 2.1.", f1:"What the first version does", f2:"Feature",
  d1:"Download IngUn Explorer", w1:"Download the file and open it", w2:"If Windows SmartScreen says the publisher is unknown, check that the file came from this page, then choose More info and Run anyway",
  a1:"Download the APK and tap to open it", a2:"If asked, allow your browser to install apps. You can turn this off again afterwards", src:"Source code on GitHub", top:"Back to top"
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
  $("dev").hidden = !!(R.windows.url || R.android.url);
  ["herodl","dw","da"].forEach(i => $(i).replaceChildren());
  if (R.windows.url || R.android.url) {
    if (R.windows.url) button("herodl", "windows", L("ดาวน์โหลดสำหรับ Windows", "Download for Windows"));
    if (R.android.url) button("herodl", "android", L("ดาวน์โหลด APK", "Download APK"));
  } else button("herodl", "windows");
  button("dw", "windows", L("ดาวน์โหลดสำหรับ Windows", "Download for Windows")); button("da", "android", L("ดาวน์โหลด APK", "Download APK"));
  const meta = p => [R.published && L("รุ่น ", "Version ") + R.version, p.size, p.requires].filter(Boolean).join(", ");
  $("mw").textContent = meta(R.windows); $("ma").textContent = meta(R.android);
  $("zip").hidden = !R.windows.portable; if (R.windows.portable) $("zip").firstElementChild.href = R.windows.portable;
  $("features").hidden = !R.features.length;
  $("feat").replaceChildren(...R.features.map(([th, en, w, a]) => {
    const tr = document.createElement("tr"), c = (t, k) => { const td = document.createElement("td"); td.textContent = t; td.className = k || ""; tr.append(td) };
    c(L(th, en)); [w, a].forEach(v => c(v ? v === "untested" ? L("รอทดสอบบนเครื่องจริง", "Awaiting tests on real devices") : L("มี", "Yes") : L("ไม่มี", "No"), v === true ? "y" : "n")); return tr;
  }));
  if (R.repo) { $("src").href = R.repo; $("src").hidden = false }
  draw();
};
$("lang").onclick = () => { lang = L("en", "th"); store("lang", lang); render() };
document.querySelectorAll("#theme button").forEach(b => b.onclick = () => { root.dataset.theme = b.dataset.t; store("theme", b.dataset.t); themeLabel() });
matchMedia("(prefers-color-scheme:dark)").addEventListener("change", themeLabel);
render();
}
