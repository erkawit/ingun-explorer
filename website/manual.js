{
const $ = id => document.getElementById(id), root = document.documentElement;
const store = (k, v) => { try { if (v === undefined) return localStorage[k]; localStorage[k] = v } catch {} };
const { GROUPS, PAGES, TOUR, KEYS } = window.MANUAL;
const DEVICES = [["windows", "Windows"], ["mac", "Mac"], ["android", "Android"]];
let lang = store("lang") || (/^th/i.test(navigator.language) ? "th" : "en");
let device = store("manualDevice"); if (!DEVICES.some(d => d[0] === device)) device = /Android/i.test(navigator.userAgent) ? "android" : /Mac/i.test(navigator.userAgent) ? "mac" : "windows";
let read = new Set((store("manualRead") || "").split(",").filter(id => PAGES.slice(1).some(p => p.id === id)));
const TOTAL = PAGES.length - 1; // the welcome page is not a chapter
let page = PAGES[0];
const L = (th, en) => lang === "th" ? th : en, T = p => p[lang === "th" ? "th" : "en"];
const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e };
const button = (cls, text, f) => { const b = el("button", cls, text); b.type = "button"; b.onclick = f; return b };

/* The mascot, redrawn from the logo so its face can change. */
const EYES = {
  open: `<g class="lid"><ellipse cx="511" cy="546" rx="30" ry="40" fill="#071045"/><ellipse cx="739" cy="546" rx="30" ry="40" fill="#071045"/><circle cx="521" cy="530" r="9" fill="#fff"/><circle cx="749" cy="530" r="9" fill="#fff"/></g>`,
  happy: `<path d="M476 560q35-48 70 0M704 560q35-48 70 0"/>`,
  wink: `<ellipse cx="511" cy="546" rx="30" ry="40" fill="#071045" stroke="none"/><path d="M704 552q35-34 70 0"/>`,
  sleep: `<path d="M476 540q35 38 70 0M704 540q35 38 70 0"/>`,
  look: `<circle cx="511" cy="546" r="46" fill="#fff" stroke-width="14"/><circle cx="739" cy="546" r="46" fill="#fff" stroke-width="14"/><circle cx="528" cy="550" r="22" fill="#071045" stroke="none"/><circle cx="756" cy="550" r="22" fill="#071045" stroke="none"/>`
};
EYES.wow = EYES.open;
const cat = (mood = "open") => `<svg class="cat" viewBox="250 160 752 806" aria-hidden="true"><path fill="#071045" stroke="light-dark(#071045,#eef3ff)" stroke-width="8" d="M262 270Q262 172 360 172H430Q478 172 502 210L540 268H712L750 210Q774 172 822 172H892Q990 172 990 270V650Q990 740 900 815 800 900 660 950 626 962 592 950 450 900 352 815 262 740 262 650Z"/><path fill="#2ba6ff" d="M292 360V275Q292 202 362 202H432Q462 202 478 226L522 290H380Q328 290 328 348 305 350 292 360Z"/><path fill="#12ead0" d="M960 360V275Q960 202 890 202H820Q790 202 774 226L730 290H872Q924 290 924 348 947 350 960 360Z"/><path fill="#fff" d="M352 348V345Q352 307 390 307H862Q900 307 900 345V348Z"/><path fill="#0055fa" d="M286 420Q286 370 336 370H916Q966 370 966 420V650Q966 725 885 795 790 875 650 926 626 935 602 926 462 875 367 795 286 725 286 650Z"/><path fill="#fff" d="M383 565Q383 480 435 430 475 400 515 430L560 463Q566 467 575 467H677Q686 467 692 463L737 430Q777 400 817 430 867 480 867 565 867 708 626 708 383 708 383 565Z"/><ellipse cx="450" cy="622" rx="30" ry="18" fill="#ffb3cd"/><ellipse cx="802" cy="622" rx="30" ry="18" fill="#ffb3cd"/><g fill="none" stroke="#071045" stroke-width="22" stroke-linecap="round" stroke-linejoin="round">${(EYES[mood] || EYES.open).replace('<g class="lid">', '<g class="lid" stroke="none">')}${mood === "wow" ? `<ellipse cx="626" cy="648" rx="22" ry="26" fill="#071045" stroke="none"/>` : `<path d="M553 605Q555 630 588 630 626 630 626 598 626 630 664 630 697 630 699 605"/>`}</g><path fill="#071045" d="M601 575Q601 564 615 564H637Q651 564 651 575 651 588 626 606 601 588 601 575Z"/><path fill="none" stroke="#4cf59a" stroke-width="54" stroke-linecap="round" stroke-linejoin="round" d="M553 783 608 840 700 750"/></svg>`;

/* The same folder with a job on its front instead of a face. */
const JOBS = {
  install: `<path d="M626 440V690M520 590 626 696 732 590M500 790H752"/>`,
  "two-panes": `<rect x="410" y="450" width="190" height="300" rx="24"/><rect x="652" y="450" width="190" height="300" rx="24"/><path d="M470 600H782M724 542 782 600 724 658"/>`,
  search: `<circle cx="590" cy="570" r="120"/><path d="M680 660 780 760"/>`,
  rename: `<path d="M430 500H620M430 610H560M430 720H520M610 740 640 640 780 500 830 550 690 690Z"/>`,
  server: `<rect x="420" y="450" width="412" height="130" rx="26"/><rect x="420" y="630" width="412" height="130" rx="26"/><path d="M500 515H502M500 695H502M620 515H750M620 695H750"/>`,
  nearby: `<circle cx="626" cy="600" r="20"/><path d="M535 690A128 128 0 0 1 535 510M717 510A128 128 0 0 1 717 690M464 760A228 228 0 0 1 464 440M788 440A228 228 0 0 1 788 760"/>`
};
const badge = id => { const s = cat().replace(/<path fill="#fff" d="M383[^>]*>.*<\/svg>/, ""); return `${s}<g fill="none" stroke="#fff" stroke-width="42" stroke-linecap="round" stroke-linejoin="round">${JOBS[id]}</g></svg>` };

const keyText = s => device !== "mac" ? s : ({ "Ctrl+Tab": "⌃Tab", "Del": "⌘⌫", "Shift+Del": "⌥⌘⌫", "Ctrl+H": "⌘⇧.", "Alt+↑": "⌘↑" }[s] || s.replace("Ctrl+", "⌘").replace("Shift+", "⇧").replace("Alt+", "⌥"));
/* [[Ctrl+F]] is a key, {{Copy}} a button in the app. */
const inline = s => s.replace(/\[\[(.+?)\]\]/g, (_, k) => `<kbd>${keyText(k)}</kbd>`).replace(/\{\{(.+?)\}\}/g, `<b class="ui">$1</b>`);
const plain = s => { const d = new DOMParser().parseFromString(inline(s), "text/html"); d.querySelectorAll("[data-p]").forEach(e => { if (!e.dataset.p.includes(device)) e.remove() }); return d.body };

const picture = f => {
  const n = f.dataset.shot, dir = { mac: "", windows: "windows/", android: "android/" }[device], size = { mac: [1600, 1000], windows: [1600, 964], android: [824, 1830] }[device], fr = el("div", "fr");
  if (device === "android") f.classList.add("ph");
  ["light", "dark"].forEach(t => { const m = new Image(...size); m.className = t === "light" ? "lt" : "dk"; m.loading = "lazy"; m.alt = f.dataset.alt; m.src = `img/tour/${dir}${n}-${t}.webp`; fr.append(m) });
  f.prepend(fr); f.append(el("figcaption", "", f.dataset.alt)); return fr;
};

const DEMOS = {
  tour(box) {
    const f = el("figure", "pic"); f.dataset.shot = "1-two-panes"; f.dataset.alt = L("แตะตัวเลขบนภาพ หรือแตะรายการด้านล่าง", "Tap a number on the picture, or an item below"); box.className = ""; box.append(f);
    const fr = picture(f), list = el("ol", "spots"), all = [];
    const pick = n => all.forEach(([a, b], i) => [a, b].forEach(x => x.setAttribute("aria-pressed", i === n)));
    TOUR[device].forEach(([x, y, th, en, th2, en2], i) => {
      const p = button("pin", i + 1, () => pick(i)); p.style.left = x + "%"; p.style.top = y + "%"; p.setAttribute("aria-label", L(th, en)); fr.append(p);
      const b = button("", undefined, () => pick(i)), t = el("span"); b.append(el("i", "", i + 1), t); t.append(el("b", "", L(th, en))); const d = el("span"); d.innerHTML = inline(L(th2, en2)); t.append(d);
      const li = el("li"); li.append(b); list.append(li); all.push([p, b]);
    });
    box.append(list); pick(0);
  },
  panes(box, say) {
    const start = [["ทะเล 1.jpg", "beach-1.jpg", 0], ["ทะเล 2.jpg", "beach-2.jpg", 0], ["แผนเที่ยว.docx", "plan.docx", 0], ["งบประมาณ.pdf", "budget.pdf", 1]].map(([a, b, s]) => ({ n: L(a, b), s, on: false }));
    let files = start, past = [], drag = null;
    const duo = el("div", "duo"), acts = el("div", "acts");
    const send = (move, names, to) => {
      const go = files.filter(f => names.includes(f.n) && f.s !== to); if (!go.length) return;
      const has = files.filter(f => f.s === to).map(f => f.n), fresh = go.filter(f => !has.includes(f.n));
      if (!fresh.length) return say(L("อีกฝั่งมีไฟล์ชื่อนี้แล้ว ในแอพจริงจะถามว่าให้ข้าม แทนที่ หรือเก็บไว้ทั้งคู่", "The other side already has that name. The real app asks whether to skip, replace or keep both."));
      past.push(files);
      files = files.filter(f => !(move && fresh.includes(f))).map(f => ({ ...f, on: false })).concat(fresh.map(f => ({ ...f, s: to, on: false })));
      draw(); say(move ? L("ย้ายแล้ว ฝั่งเดิมไม่มีไฟล์นี้อีก", "Moved. It is gone from the first side.") : L("คัดลอกแล้ว ตอนนี้มีทั้งสองฝั่ง", "Copied. Both sides have it now."));
    };
    const chosen = () => files.filter(f => f.on);
    const draw = () => {
      duo.replaceChildren(...[0, 1].map(s => {
        const b = el("div", "box"); b.append(el("b", "", s ? L("งานของฉัน", "My work") : L("ทริปทะเล", "Beach trip")));
        files.filter(f => f.s === s).forEach(f => {
          const r = button("f", f.n, () => { const on = !f.on; files = files.map(x => x.s !== s ? { ...x, on: false } : x.n === f.n ? { ...x, on } : x); draw() });
          r.style.setProperty("--c", /jpg/.test(f.n) ? "var(--green)" : /pdf/.test(f.n) ? "#ff7d9c" : "var(--sky)"); r.setAttribute("aria-pressed", f.on); r.draggable = true;
          r.ondragstart = e => { drag = { from: s, names: f.on ? chosen().map(x => x.n) : [f.n] }; e.dataTransfer.setData("text/plain", f.n) }; b.append(r);
        });
        b.ondragover = e => { if (drag && drag.from !== s) { e.preventDefault(); b.classList.add("over") } }; b.ondragleave = () => b.classList.remove("over");
        b.ondrop = e => { e.preventDefault(); if (drag) send(true, drag.names, s); drag = null }; return b;
      }));
      const c = chosen(); [copy, move].forEach(b => b.disabled = !c.length); undo.disabled = !past.length;
    };
    const act = m => () => { const c = chosen(); send(m, c.map(f => f.n), 1 - c[0].s) };
    const hint = k => device === "android" ? "" : ` (${k})`;
    const copy = button("btn", L("คัดลอกไปอีกแผง", "Copy to other pane") + hint("F5"), act(false)), move = button("btn go", L("ย้ายไปอีกแผง", "Move to other pane") + hint("F6"), act(true));
    const undo = button("btn", L("เลิกทำ", "Undo"), () => { files = past.pop().map(f => ({ ...f, on: false })); draw(); say(L("ย้อนกลับให้แล้ว เหมือนไม่มีอะไรเกิดขึ้น", "Undone, as if nothing happened.")) });
    acts.append(copy, move, undo); box.append(duo, acts); draw(); say(L("แตะเลือกไฟล์ก่อน แล้วกดปุ่ม หรือลากข้ามฝั่งด้วยเมาส์", "Tap a file to select it, then press a button, or drag it across with a mouse."));
  },
  search(box, say) {
    const files = L(["ทริปทะเล 2026.docx", "ตั๋วรถไฟ ทริปทะเล.pdf", "งบทริป 2025.xlsx", "รายงาน 2026.pdf", "รายงาน 2025.pdf", "IMG_2041.jpg", "IMG_2044.jpg"], ["beach trip 2026.docx", "train ticket trip.pdf", "trip budget 2025.xlsx", "report 2026.pdf", "report 2025.pdf", "IMG_2041.jpg", "IMG_2044.jpg"]);
    const i = el("input"), chips = el("div", "chips"), list = el("div", "list"); i.type = "text"; i.setAttribute("aria-label", L("คำค้นหา", "Search words")); i.autocomplete = "off";
    const draw = () => {
      const w = i.value.toLowerCase().split(/\s+/).filter(Boolean), hit = files.filter(f => w.every(t => /[*?]/.test(t) ? new RegExp("^" + t.replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".") + "$").test(f.toLowerCase()) : f.toLowerCase().includes(t)));
      list.replaceChildren(...(hit.length ? hit : [L("ไม่พบผลลัพธ์", "No results")]).map(f => el("div", hit.length ? "f" : "", f))); say(L(`เจอ ${hit.length} จาก ${files.length} ไฟล์`, `${hit.length} of ${files.length} files`));
    };
    L(["รายงาน 2026", "*.pdf", "IMG_204?.jpg"], ["report 2026", "*.pdf", "IMG_204?.jpg"]).forEach(t => chips.append(button("btn", t, () => { i.value = t; draw() })));
    i.oninput = draw; box.append(i, chips, list); draw();
  },
  rename(box, say) {
    const files = ["IMG_2041.jpg", "IMG_2044.jpg", "IMG_2047.jpg", "IMG_2050.jpg"], lab = el("label", "", L("รูปแบบ", "Pattern")), i = el("input"), chips = el("div", "chips"), list = el("div", "list"); i.type = "text"; i.value = L("ทริปทะเล {nnn}", "Beach trip {nnn}"); lab.append(i);
    const draw = () => {
      let ok = true; const names = files.map((f, n) => i.value.replace(/\{(name|date|n+)\}/g, (_, k) => k === "name" ? f.slice(0, -4) : k === "date" ? "2026-12-05" : String(n + 1).padStart(k.length, "0")) + ".jpg");
      if (new Set(names).size < names.length || !i.value.trim() || /[<>:"\\/|?*]/.test(i.value)) ok = false;
      list.replaceChildren(...files.map((f, n) => { const r = el("div", "ren"); r.append(el("span", "", f), el("span", "", "→"), el("b", "", names[n])); return r }));
      say(ok ? L("ชื่อไม่ซ้ำกัน พร้อมกดเปลี่ยนชื่อ", "No clashes, ready to rename.") : L("มีชื่อที่ใช้ไม่ได้หรือซ้ำกัน ลองเติม {n} ดู", "Some names are invalid or the same. Try adding {n}."));
    };
    ["{nnn}", "{date}", "{name}"].forEach(t => chips.append(button("btn", "+ " + t, () => { i.value += " " + t; draw() }))); chips.append(button("btn", L("ล้าง", "Clear"), () => { i.value = ""; draw(); i.focus() }));
    i.oninput = draw; box.append(lab, chips, list); draw();
  },
  quiz(box, say) {
    const pool = KEYS.flatMap(g => g.rows).filter(r => r.quiz), ask = el("p"), acts = el("div", "acts"); let last, score = 0, n = 0;
    const next = () => {
      const q = pool.filter(r => r !== last).sort(() => Math.random() - .5)[0]; last = q; ask.textContent = L("อยาก", "You want to: ") + L(q.th, q.en) + L(" กดปุ่มไหน", "");
      const opts = [q, ...pool.filter(r => r !== q).sort(() => Math.random() - .5).slice(0, 2)].sort(() => Math.random() - .5);
      acts.replaceChildren(...opts.map(o => button("btn", keyText(o.k[0]), () => { n++; if (o === q) score++; say((o === q ? L("ถูกต้อง เก่งมาก", "Right, well done") : L("ข้อที่แล้วยังไม่ใช่ คำตอบคือ ", "Not quite. The last answer was ") + keyText(q.k[0])) + L(`  ได้ ${score} จาก ${n}`, `  Score ${score} of ${n}`)); next(); acts.firstChild.focus({ preventScroll: true }) })));
    };
    box.append(ask, acts); next(); say(L("เลือกคำตอบได้เลย", "Pick an answer"));
  }
};
const TITLES = { panes: ["ลองเล่น: ส่งไฟล์ข้ามฝั่ง", "Try it: send files across"], search: ["ลองเล่น: หาไฟล์ให้เจอ", "Try it: find the file"], rename: ["ลองเล่น: ตั้งชื่อทั้งชุด", "Try it: name the whole set"], quiz: ["เกมทายปุ่มลัด", "Shortcut quiz"] };

const keyTable = box => KEYS.forEach(g => {
  const w = el("div", "wide"), t = el("table"), h = el("tr"); h.append(el("th", "", L(g.th, g.en)), el("th", "", L("ปุ่ม", "Keys"))); t.append(h);
  g.rows.forEach(r => { const tr = el("tr"), k = el("td"); r.k.forEach(x => k.append(el("kbd", "", keyText(x)))); tr.append(el("td", "", L(r.th, r.en[0].toUpperCase() + r.en.slice(1))), k); t.append(tr) }); w.append(t); box.append(w);
});

const drawNav = () => {
  $("nav").replaceChildren(...GROUPS.flatMap(g => [el("h2", "", L(g.th, g.en)), ...PAGES.filter(p => p.g === g.id).flatMap(p => { const n = PAGES.indexOf(p), a = el("a"); a.href = "#" + p.id; const t = el("span", "tick" + (read.has(p.id) ? " y" : ""), read.has(p.id) ? "" : n || ""); if (!n) t.innerHTML = cat("happy"); if (read.has(p.id)) { t.setAttribute("role", "img"); t.setAttribute("aria-label", L("อ่านแล้ว", "Read")) } a.append(t, el("span", "", T(p).t)); if (p !== page) return a; a.setAttribute("aria-current", "page"); return [a, ...(n ? [...$("page").querySelectorAll("h2")].map((h, i) => { const x = el("a", "sub", `${n}.${i + 1} ${h.textContent}`); x.href = "#" + h.id; return x }) : [])] })]));
  const n = read.size, all = TOTAL, d = el("div"), b = el("div", "bar"), i = el("i"); i.style.width = n / all * 100 + "%"; b.append(i);
  d.append(el("span", "", n === all ? L("อ่านครบทุกบทแล้ว เก่งมาก", "Every page read. Well done!") : L(`อ่านแล้ว ${n} จาก ${all} บท`, `${n} of ${all} pages read`)), b); $("score").innerHTML = cat(n === all ? "happy" : n ? "open" : "sleep"); $("score").append(d);
};
const done = id => { if (read.has(id) || id === PAGES[0].id) return; read.add(id); store("manualRead", [...read].join(",")); drawNav(); if (read.size === TOTAL) party() };
const party = () => { if ($("page").querySelector(".party")) return; const b = el("div", "party"); b.innerHTML = cat("happy"); b.append(el("b", "", L("อ่านครบทุกบทแล้ว", "You have read every page")), el("p", "", L("น้อง IngUn ภูมิใจในตัวคุณ ไปจัดไฟล์กันเถอะ", "The IngUn cat is proud of you. Time to tidy some files."))); $("page").querySelector(".next").before(b) };

let watch;
const render = (scroll = true) => {
  const [id, part] = decodeURIComponent(location.hash.slice(1)).split("/"); page = PAGES.find(p => p.id === id) || PAGES[0];
  const p = T(page), at = PAGES.indexOf(page), main = $("page"), body = el("div"), home = at === 0;
  root.lang = lang; document.title = (home ? "" : p.t + " | ") + L("คู่มือใช้งาน IngUn Explorer", "IngUn Explorer user guide");
  if (home) { const h = el("div", "hello"), t = el("div"), go = el("a", "btn", L("เริ่มจากติดตั้งแอพ", "Start with installing")); go.href = "#install"; t.append(el("h1", "", p.h), el("p", "sum", p.s), go); h.innerHTML = cat("happy"); h.prepend(t); body.append(h) }
  else { const g = GROUPS.find(g => g.id === page.g), h = el("div", "top"), t = el("div"); t.append(el("p", "crumb", L("บทที่ ", "Chapter ") + at + " / " + L(g.th, g.en)), el("h1", "", p.t), el("p", "sum", p.s)); h.innerHTML = cat(page.mood); h.prepend(t); body.append(h) }
  const dev = el("div", "dev"); dev.setAttribute("role", "group"); dev.setAttribute("aria-label", L("อุปกรณ์ของคุณ", "Your device"));
  DEVICES.forEach(([k, n]) => { const b = button("", n, () => { device = k; store("manualDevice", k); const y = scrollY; render(false); scrollTo(0, y); $("page").querySelector('.dev [aria-pressed="true"]').focus({ preventScroll: true }) }); b.setAttribute("aria-pressed", k === device); dev.append(b) });
  const text = plain(p.b); if (home) { dev.style.marginTop = "24px" } body.append(dev, ...text.childNodes);
  body.querySelectorAll("h2").forEach((h, i) => h.id = page.id + "/" + (i + 1));
  body.querySelectorAll(".tip,.warn").forEach(t => { const d = el("div"); d.append(...t.childNodes); t.innerHTML = cat(t.dataset.mood || (t.className === "tip" ? "wink" : "wow")); t.append(d) });
  body.querySelectorAll("[data-shot]").forEach(picture);
  body.querySelectorAll("[data-keys]").forEach(keyTable);
  body.querySelectorAll("[data-demo]").forEach(b => { const k = b.dataset.demo; b.className = "demo"; let say = () => {}, out; if (TITLES[k]) { const h = el("div", "h"); h.innerHTML = cat("wink"); h.append(el("span", "", L(...TITLES[k]))); b.append(h); out = el("p", "say"); out.setAttribute("aria-live", "polite"); say = s => out.textContent = s } DEMOS[k](b, say); if (out) b.append(out) });
  body.querySelectorAll(".pic img").forEach(m => { if (m.closest("[data-demo]")) return; const a = el("a", m.className); a.href = m.src; a.target = "_blank"; a.rel = "noopener"; a.setAttribute("aria-label", L("เปิดภาพขนาดเต็ม: ", "Open full-size picture: ") + m.alt); m.className = ""; m.replaceWith(a); a.append(m) });
  body.querySelectorAll("[data-cards]").forEach(c => { c.className = "cards"; c.dataset.cards.split(" ").forEach((id, i) => { const q = PAGES.find(x => x.id === id), a = el("a"), s = el("span"); a.href = "#" + id; a.style.setProperty("--k", ["var(--skysoft)", "var(--mintsoft)", "var(--greensoft)"][i % 3]); a.innerHTML = badge(id); s.append(el("b", "", T(q).t), el("small", "", T(q).s)); a.append(s); c.append(a) }) });
  const nx = el("div", "next"); [[at - 1, L("ก่อนหน้า", "Previous")], [at + 1, L("บทต่อไป", "Next")]].forEach(([i, l]) => { const q = PAGES[i] || (i > 0 && PAGES[0]); if (!q) return; const a = el("a"); a.href = "#" + q.id; a.append(el("small", "", PAGES[i] ? l : L("จบแล้ว", "The end")), document.createTextNode(PAGES[i] ? T(q).t : L("กลับหน้าแรกของคู่มือ", "Back to the first page"))); nx.append(a) }); body.append(nx);
  main.replaceChildren(...body.childNodes);
  $("skip").textContent = L("ข้ามไปเนื้อหา", "Skip to content"); $("here").textContent = L("คู่มือใช้งาน", "User guide"); $("get").textContent = L("ดาวน์โหลดแอพ", "Download the app");
  $("lang").textContent = L("English", "ไทย"); $("lang").lang = L("en", "th"); $("q").placeholder = L("ค้นหาในคู่มือ", "Search the guide"); $("q").setAttribute("aria-label", $("q").placeholder); $("menu").textContent = L("สารบัญ", "Contents");
  themeButton(); drawNav(); if (read.size === TOTAL) party();
  watch?.disconnect(); watch = new IntersectionObserver(e => { if (e.some(x => x.isIntersecting)) done(page.id) }); watch.observe(nx);
  if (scroll) { const h = part && document.getElementById(page.id + "/" + part); h ? h.scrollIntoView() : scrollTo(0, 0) }
};
const open = v => { $("side").classList.toggle("open", v); $("menu").setAttribute("aria-expanded", v) };
$("skip").onclick = e => { e.preventDefault(); $("page").focus() };
$("menu").onclick = () => { $("q").value = ""; find(); open(!$("side").classList.contains("open")) };
const find = () => {
  const q = $("q").value.trim().toLowerCase(); $("nav").hidden = $("score").hidden = !!q; $("hits").hidden = !q; if (!q) return;
  const words = q.split(/\s+/), out = [];
  PAGES.forEach(p => {
    const parts = [[p.id, T(p).t, T(p).t + " " + T(p).s + " "]]; let n = 0;
    for (const e of plain(T(p).b).children) { if (e.tagName === "H2") parts.push([p.id + "/" + ++n, T(p).t + ": " + e.textContent, e.textContent + " "]); else if (e.dataset.keys !== undefined) KEYS.forEach(g => g.rows.forEach(r => parts.at(-1)[2] += L(r.th, r.en) + " " + r.k.map(keyText).join(" ") + ", ")); else parts.at(-1)[2] += [...e.querySelectorAll("li,summary,p,td")].map(x => x.textContent).join(" ") + (e.children.length && e.querySelector("li,summary,p,td") ? " " : e.textContent + " ") }
    parts.forEach(([id, t, s]) => { const low = (t + " " + s).toLowerCase(); if (words.every(w => low.includes(w))) out.push([words.every(w => t.toLowerCase().includes(w)) ? 0 : 1, id, t, s.replace(/\s+/g, " ")]) });
  });
  out.sort((a, b) => a[0] - b[0]);
  $("hits").replaceChildren(...out.slice(0, 12).map(([, id, t, s]) => {
    const a = el("a"), m = el("small"), i = Math.max(0, s.toLowerCase().indexOf(words[0])), from = Math.max(0, i - 24); a.href = "#" + id; a.append(el("b", "", t));
    if (s.toLowerCase().includes(words[0])) m.append((from ? "…" : "") + s.slice(from, i).replace(/^[\u0e31\u0e33-\u0e3a\u0e47-\u0e4e]+/, ""), el("mark", "", s.slice(i, i + words[0].length)), s.slice(i + words[0].length, i + 60) + "…"); a.append(m); return a;
  }));
  if (!out.length) { const d = el("div", "none"); d.innerHTML = cat("look"); d.append(el("p", "", L("ไม่เจอคำนี้ ลองใช้คำที่สั้นลง", "Nothing found. Try a shorter word."))); $("hits").append(d) }
};
$("q").oninput = () => { find(); open(!!$("q").value.trim()) };
$("side").addEventListener("click", e => { if (e.target.closest("a")) { open(false); $("q").value = ""; find() } });
addEventListener("keydown", e => { if (e.key === "Escape") open(false); if (e.key === "/" && !/INPUT|TEXTAREA/.test(document.activeElement.tagName)) { e.preventDefault(); $("q").focus() } });
const dark = () => root.dataset.theme ? root.dataset.theme === "dark" : matchMedia("(prefers-color-scheme:dark)").matches;
const themeButton = () => { $("theme").innerHTML = dark() ? '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 3v2M12 19v2M3 12h2M19 12h2M5.600 5.600 7 7M17 17l1.400 1.400M5.600 18.400 7 17M17 7l1.400-1.400"/></svg>' : '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.500A8.500 8.500 0 0 1 9.500 4 8.500 8.500 0 1 0 20 14.500z"/></svg>'; $("theme").setAttribute("aria-label", dark() ? L("ใช้โทนสว่าง", "Use the light theme") : L("ใช้โทนมืด", "Use the dark theme")) };
$("theme").onclick = () => { root.dataset.theme = dark() ? "light" : "dark"; store("theme", root.dataset.theme); themeButton() };
matchMedia("(prefers-color-scheme:dark)").addEventListener("change", themeButton);
$("lang").onclick = () => { lang = L("en", "th"); store("lang", lang); find(); render(false) };
addEventListener("hashchange", () => { render(); $("page").focus({ preventScroll: true }) });
render();
}
