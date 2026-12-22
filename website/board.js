{
const API = "https://daflasetwiuabuqmjprn.supabase.co/rest/v1/rpc/board_", APIKEY = "sb_publishable_52kgVYKLmhk_bJwV7hZspQ_DzjDO6mC"; // public by design: the database only answers the board_* functions
const $ = id => document.getElementById(id), root = document.documentElement;
const EN = {
  skip:"Skip to the posts", n1:"Download", n2:"User guide", n3:"Community board",
  h1:"Tell us what would make IngUn better", sub:"Share an idea, report a problem, or ask other users. No account needed.",
  r0:"Before you post", r1:"Everyone can see your post. Leave out phone numbers, email addresses, passwords and server addresses",
  r2:"Links are not allowed, to keep spam out", r3:"You can delete your own posts from the browser you wrote them in",
  r4:"The database keeps your nickname, your message and a random browser code that shows which posts are yours. It does not keep your IP address. To stop spam it uses a code made from the IP address, with a new key every day. Vercel and Supabase, who host this, may keep access logs of their own",
  f1:"Home", f2:"Source code on GitHub", f3:"Moderator"
};
const KINDS = [["idea", "ข้อเสนอแนะ", "Idea"], ["bug", "แจ้งปัญหา", "Problem"], ["ask", "ถามตอบ", "Question"], ["talk", "พูดคุย", "Chat"]];
const ERR = {
  net:["ติดต่อเว็บบอร์ดไม่ได้ ตรวจอินเทอร์เน็ตแล้วลองอีกครั้ง", "Can't reach the board. Check your connection and try again."],
  short:["พิมพ์ข้อความอย่างน้อย 3 ตัวอักษร", "Write at least 3 characters."],
  long:["ข้อความยาวได้ไม่เกิน 2,000 ตัวอักษร และชื่อไม่เกิน 40", "Messages can be up to 2,000 characters and names up to 40."],
  link:["ใส่ลิงก์หรือชื่อเว็บไม่ได้ ลบออกแล้วโพสต์อีกครั้ง", "Links and site names aren't allowed. Remove them and post again."],
  name:["ชื่อนี้สงวนไว้ให้ทีมงาน เลือกชื่ออื่น", "That name is reserved for the team. Choose another."],
  slow:["ทำรายการถี่เกินไป รอสัก 10 นาทีแล้วลองใหม่", "That's a lot at once. Wait about 10 minutes and try again."],
  busy:["วันนี้มีโพสต์เต็มจำนวนแล้ว ลองใหม่พรุ่งนี้", "The board has reached today's limit. Try again tomorrow."],
  twice:["มีข้อความเดียวกันนี้อยู่แล้ว", "The same message has already been posted."],
  full:["โพสต์นี้มีคำตอบครบ 100 ข้อแล้ว ตั้งโพสต์ใหม่ได้", "This post already has 100 replies. Start a new one."],
  missing:["โพสต์นี้ถูกลบหรือซ่อนไปแล้ว", "This post has been removed or hidden."],
  closed:["เว็บบอร์ดปิดรับโพสต์ชั่วคราว", "The board isn't taking new posts right now."],
  key:["รหัสผู้ดูแลไม่ถูกต้อง หรือลองผิดเกิน 10 ครั้งใน 1 ชั่วโมง", "Wrong moderator key, or more than 10 wrong tries in an hour."],
  weak:["รหัสใหม่ต้องยาว 12 ถึง 72 ตัวอักษรภาษาอังกฤษหรือตัวเลข", "The new key must be 12 to 72 letters or digits."]
};
const say = code => L(...(ERR[code] || ["ทำรายการไม่สำเร็จ ลองอีกครั้ง", "That didn't work. Try again."]));
const store = (k, v) => { try { if (v === undefined) return localStorage[k]; localStorage[k] = v } catch {} };
const nodes = [...document.querySelectorAll("[data-i]")], TH = {};
nodes.forEach(n => TH[n.dataset.i] = n.textContent);
const TITLE = document.title;
let lang = store("lang") || (/^th/i.test(navigator.language) ? "th" : "en");
const L = (th, en) => lang === "th" ? th : en;

let token = store("board");
if (!/^[0-9a-f]{32}$/.test(token || "")) token = "";
// The code is made on the first post or reaction, so a visitor who only reads leaves nothing behind.
const mine = () => { if (!token) { token = [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, "0")).join(""); store("board", token) } return token };
let key = null; try { key = sessionStorage.board || null } catch {}
const keep = k => { key = k; try { k ? sessionStorage.board = k : delete sessionStorage.board } catch {} };

const call = async (fn, body) => {
  try {
    const r = await fetch(API + fn, { method: "POST", headers: { "Content-Type": "application/json", apikey: APIKEY }, body: JSON.stringify(body), signal: AbortSignal.timeout(15000) });
    return r.ok ? await r.json() : { error: "net" };
  } catch { return { error: "net" } }
};

// Every visible word goes through textContent, so nothing a visitor writes can become HTML.
const el = (tag, props = {}, ...kids) => { const e = document.createElement(tag); for (const [k, v] of Object.entries(props)) k in e && k !== "form" ? e[k] = v : e.setAttribute(k, v); e.append(...kids); return e };
const icon = k => { const ns = "http://www.w3.org/2000/svg", s = document.createElementNS(ns, "svg"), u = document.createElementNS(ns, "use"); s.setAttribute("class", "i"); s.setAttribute("aria-hidden", "true"); u.setAttribute("href", "#i-" + k); s.append(u); return s };
const kindName = k => { const x = KINDS.find(x => x[0] === k); return L(x[1], x[2]) };
const when = at => {
  const d = new Date(at), m = (Date.now() - d) / 6e4, f = new Intl.RelativeTimeFormat(lang, { numeric: "auto" });
  return m < 1 ? L("เมื่อสักครู่", "just now") : m < 60 ? f.format(-Math.floor(m), "minute") : m < 1440 ? f.format(-Math.floor(m / 60), "hour") : m < 10080 ? f.format(-Math.floor(m / 1440), "day") : d.toLocaleDateString(lang === "th" ? "th-TH" : "en-GB", { day: "numeric", month: "short", year: "numeric" });
};

let posts = [], more = false, kind = null, sort = "new", failed = "", loading = true, open = true, answering = null, fresh = null, mod = null, turn = 0;
const drafts = { name: store("board-name") || "" };

const load = async skip => {
  const t = ++turn; if (!skip) { loading = true; failed = ""; feed() }
  const r = await call("list", { p_token: token || null, p_kind: kind, p_sort: sort, p_skip: skip || 0 });
  if (t !== turn) return;
  loading = false; failed = r.error || "";
  if (!r.error) { open = r.open; more = r.more; posts = skip ? [...posts, ...r.posts.filter(p => !posts.some(q => q.id === p.id))] : r.posts; if (!skip) form() }
  feed();
};

const react = async (p, k) => {
  const on = !p[k === "heart" ? "hearted" : "liked"], old = { ...p };
  p[k === "heart" ? "hearted" : "liked"] = on; p[k + "s"] += on ? 1 : -1; redraw(p, "." + k);
  const r = await call("react", { p_token: mine(), p_id: p.id, p_kind: k, p_on: on });
  if (r.error) { Object.assign(p, { hearted: old.hearted, liked: old.liked, hearts: old.hearts, likes: old.likes }); redraw(p, "." + k, say(r.error)) } else { p.hearts = r.hearts; p.likes = r.likes; redraw(p, "." + k) }
};
const redraw = (p, focus, note) => {
  const now = document.querySelector(`[data-id="${p.id}"]>.does`); if (!now) return;
  const had = now.contains(document.activeElement), next = does(p, note); now.replaceWith(next); if (had) next.querySelector(focus)?.focus();
};
// Deleting and reporting ask once more on the same button.
const twice = (label, sure, act, cls = "") => {
  const b = el("button", { type: "button", className: cls }, label); let t;
  b.onclick = () => { if (b.classList.contains("sure")) { clearTimeout(t); b.disabled = true; act(b) } else { b.textContent = sure; b.classList.add("sure"); t = setTimeout(() => { b.textContent = label; b.classList.remove("sure") }, 5000) } };
  return b;
};
const does = (p, note) => {
  const d = el("div", { className: "does" });
  if (p.status === "ok") {
    for (const [k, on, n, th, en] of [["heart", p.hearted, p.hearts, "หัวใจ", "Love"], ["like", p.liked, p.likes, "ไลก์", "Like"]])
      d.append(el("button", { type: "button", className: k, "aria-pressed": on, "aria-label": L(th, en) + " " + n, title: L(th, en), onclick: () => react(p, k) }, icon(k), String(n)));
    if (p.replies && (open || key)) d.append(el("button", { type: "button", className: "reply", onclick: () => { answering = answering === p.id ? null : p.id; feed(); document.querySelector(".answer textarea")?.focus() } }, icon("reply"), L("ตอบ", "Reply")));
  }
  if (p.mine) d.append(twice(L("ลบ", "Delete"), L("ยืนยันลบ", "Delete for good"), async () => { const r = await call("delete", { p_token: mine(), p_id: p.id }); r.error ? redraw(p, "", say(r.error)) : load() }, "end"));
  else if (p.status === "ok" && !p.team) d.append(twice(L("แจ้งไม่เหมาะสม", "Report"), L("ยืนยันแจ้ง", "Confirm report"), async () => { const r = await call("report", { p_token: mine(), p_id: p.id }); redraw(p, "", r.error ? say(r.error) : L("ขอบคุณ ส่งให้ผู้ดูแลตรวจแล้ว", "Thanks, a moderator will look at it")) }, "end"));
  if (key && mod) d.append(...judge(p));
  if (note) d.append(el("span", { className: "say", role: "status" }, note));
  return d;
};
const card = (p, tools = does) => {
  const a = el("article", { className: "post" + (fresh === p.id ? " new" : ""), "data-id": p.id });
  if (p.status === "gone") a.append(el("p", { className: "gone" }, L("เจ้าของลบโพสต์นี้แล้ว", "The writer deleted this post")));
  else {
    const w = el("div", { className: "who" }, el("b", {}, p.name || L("ไม่ระบุชื่อ", "Anonymous")));
    if (p.team) w.append(el("span", { className: "tag team" }, L("ทีมงาน", "Team")));
    if (p.replies || p.reports !== undefined) w.append(el("span", { className: "tag" }, kindName(p.kind)));
    if (p.status === "held") w.append(el("span", { className: "tag wait" }, L("รอผู้ดูแลตรวจ", "Waiting for a moderator")));
    w.append(el("time", { dateTime: p.at, title: new Date(p.at).toLocaleString(lang) }, when(p.at)));
    a.append(w, el("p", { className: "body" }, p.body), tools(p));
  }
  if (answering === p.id) a.append(answer(p));
  if (p.replies?.length) a.append(el("div", { className: "replies" }, ...p.replies.map(r => card(r))));
  return a;
};

const field = (label, input) => el("label", {}, label, input);
const nameField = () => field(L("ชื่อเล่น (ไม่ใส่ก็ได้)", "Nickname (optional)"), el("input", { type: "text", name: "name", maxLength: 40, autocomplete: "off", value: drafts.name, oninput: e => drafts.name = e.target.value }));
const bodyField = (id, label, hint) => field(label, el("textarea", { name: "body", maxLength: 2000, required: true, placeholder: hint, value: drafts[id] || "", oninput: e => drafts[id] = e.target.value }));
const trap = () => el("div", { className: "trap", "aria-hidden": "true" }, el("input", { type: "text", name: "website", tabIndex: -1, autocomplete: "off" }));
const send = (f, id, parent) => async e => {
  e.preventDefault();
  const b = f.querySelector(".go2"), s = f.querySelector(".say"), v = new FormData(f), show = (t, c) => { s.textContent = t; s.className = "say " + c };
  if (v.get("body").trim().length < 3) { show(say("short"), "bad"); f.querySelector("textarea").focus(); return }
  b.disabled = true; show(L("กำลังส่ง", "Sending"), "");
  const r = await call("post", { p_token: mine(), p_body: v.get("body"), p_name: v.get("name"), p_kind: v.get("kind") || "talk", p_parent: parent?.id ?? null, p_trap: v.get("website"), p_key: key });
  b.disabled = false;
  if (r.error) return show(say(r.error), "bad");
  store("board-name", drafts.name); drafts[id] = ""; fresh = r.post.id;
  if (parent) { delete r.post.replies; parent.replies.push(r.post); answering = null; feed(); document.querySelector(`[data-id="${parent.id}"] .reply`)?.focus({ preventScroll: true }) }
  else { if (kind && kind !== r.post.kind) kind = null; sort = "new"; bars(); form(r.post.status === "held" ? L("ส่งแล้ว โพสต์จะขึ้นหลังผู้ดูแลตรวจ", "Sent. It will appear after a moderator checks it.") : L("โพสต์แล้ว ขอบคุณที่ช่วยกันพัฒนา", "Posted. Thank you for helping.")); load() }
};
const picked = () => $("form").querySelector("[name=kind]:checked")?.value || "idea";
const form = note => {
  const f = $("form"), k = picked(), had = note === undefined && f.contains(document.activeElement) ? document.activeElement : null;
  if (had && f.lang === lang && open) return; // don't pull the form from under someone typing
  f.lang = lang;
  if (!open && !key) return f.replaceChildren(el("p", {}, say("closed")));
  const set = el("fieldset", { className: "kinds" }, el("legend", {}, L("เรื่องอะไร", "What is it about?")), ...KINDS.map(([v, th, en]) => el("label", {}, el("input", { type: "radio", name: "kind", value: v, checked: v === k }), el("span", {}, L(th, en)))));
  f.replaceChildren(set, bodyField("new", L("ข้อความ", "Message"), L("เช่น อยากให้แตะสองครั้งเพื่อเปลี่ยนชื่อไฟล์ได้", "For example: let me rename a file with a double tap")), trap(),
    el("div", { className: "foot2" }, nameField(), el("button", { className: "go2" }, key ? L("โพสต์ในนามทีมงาน", "Post as the team") : L("โพสต์", "Post"))), el("p", { className: "say" + (note ? " good" : ""), role: "status" }, note || ""));
  f.noValidate = true; f.onsubmit = send(f, "new");
};
const answer = p => {
  const f = el("form", { className: "answer", noValidate: true });
  f.append(bodyField("r" + p.id, L("ตอบกลับ", "Your reply"), ""), trap(), el("div", { className: "foot2" }, nameField(), el("button", { type: "button", className: "alt2", onclick: () => { answering = null; feed() } }, L("ยกเลิก", "Cancel")), el("button", { className: "go2" }, L("ส่งคำตอบ", "Send reply"))), el("p", { className: "say", role: "status" }));
  f.onsubmit = send(f, "r" + p.id, p); return f;
};

const feed = () => {
  const box = $("feed"); box.setAttribute("aria-busy", loading);
  const none = (title, text, btn) => { const d = el("div", { className: "none" }, el("img", { src: "img/logo.png", alt: "", width: 72, height: 72 }), el("b", {}, title), text); if (btn) d.append(el("br"), btn); return d };
  if (failed && !posts.length) box.replaceChildren(none(L("เปิดเว็บบอร์ดไม่ได้ตอนนี้", "The board can't be opened right now"), say(failed), el("button", { type: "button", className: "alt2", onclick: () => load() }, L("ลองอีกครั้ง", "Try again"))));
  else if (posts.length) box.replaceChildren(...posts.map(p => card(p)), ...(failed ? [el("p", { className: "say bad" }, say(failed))] : []));
  else box.replaceChildren(loading ? el("p", { className: "none" }, L("กำลังโหลดโพสต์", "Loading posts")) : none(L("ยังไม่มีโพสต์ในหมวดนี้", "No posts here yet"), L("เป็นคนแรกที่เริ่มคุยกัน", "Be the first to start the conversation")));
  $("more").hidden = !more || loading; $("more").textContent = L("ดูโพสต์เพิ่ม", "Show more posts");
};
const bars = () => {
  const make = (box, list, cur, pick, label) => { box.setAttribute("aria-label", label); const i = [...box.children].indexOf(document.activeElement); box.replaceChildren(...list.map(([v, t]) => el("button", { type: "button", "aria-pressed": v === cur, onclick: () => pick(v) }, t))); if (i >= 0) box.children[i].focus() };
  const go = () => { bars(); posts = []; more = false; load() };
  make($("kinds"), [[null, L("ทั้งหมด", "All")], ...KINDS.map(([k, th, en]) => [k, L(th, en)])], kind, v => { kind = v; go() }, L("หมวด", "Topic"));
  make($("sorts"), [["new", L("ล่าสุด", "Newest")], ["top", L("ถูกใจมากสุด", "Most liked")]], sort, v => { sort = v; go() }, L("เรียงตาม", "Sort by"));
};

// Moderator tools, opened from the footer or at /board#mod.
const admin = async (what, id, next) => { const r = await call("admin", { p_key: key, p_do: what, p_id: id ?? null, p_new: next ?? null }); if (!r.error) { if (next) keep(next); mod = r; open = r.open } return r };
const judge = p => {
  const act = what => async () => { const r = await admin(what, p.id); modbox(r.error && say(r.error)); load() };
  const out = [twice(L("ลบโดยผู้ดูแล", "Remove"), L("ยืนยันลบถาวร", "Remove for good"), act("remove"))];
  if (p.reports !== undefined) out.unshift(el("button", { type: "button", onclick: act("approve") }, L("อนุมัติ", "Approve")));
  return out;
};
const modbox = note => {
  const m = $("mod"); if (location.hash === "#mod") m.hidden = false;
  const line = el("p", { className: "say bad", role: "status" }, note || "");
  if (!key || !mod) {
    const i = el("input", { type: "password", autocomplete: "current-password" }), f = el("form", {}, el("div", { className: "foot2" }, field(L("รหัสผู้ดูแล", "Moderator key"), i), el("button", { className: "go2" }, L("เข้าดูแล", "Sign in"))));
    f.onsubmit = async e => { e.preventDefault(); keep(i.value.trim()); const r = await admin("list"); if (r.error) keep(null); modbox(r.error && say(r.error)); if (!r.error) { form(); feed() } };
    return m.replaceChildren(el("h2", {}, L("สำหรับผู้ดูแล", "For moderators")), f, line);
  }
  const act = (...a) => async () => { const r = await admin(...a); modbox(r.error && say(r.error)); form(); feed() };
  const b = (t, f) => el("button", { type: "button", className: "alt2", onclick: f }, t);
  const nk = el("input", { type: "password", autocomplete: "new-password" }), kf = el("form", {}, el("div", { className: "foot2" }, field(L("ตั้งรหัสผู้ดูแลใหม่ (12 ตัวขึ้นไป)", "New moderator key (12 or more)"), nk), el("button", { className: "alt2" }, L("เปลี่ยนรหัส", "Change key"))));
  kf.onsubmit = async e => { e.preventDefault(); const r = await admin("rekey", null, nk.value.trim()); modbox(r.error ? say(r.error) : L("เปลี่ยนรหัสแล้ว ใช้รหัสใหม่ในครั้งต่อไป", "Key changed. Use the new one next time.")); if (!r.error) $("mod").querySelector(".say").className = "say good" };
  m.replaceChildren(el("h2", {}, L("สำหรับผู้ดูแล", "For moderators")),
    el("div", { className: "foot2" }, b(mod.open ? L("ปิดรับโพสต์ใหม่", "Stop new posts") : L("เปิดรับโพสต์", "Allow new posts"), act(mod.open ? "close" : "open")), b(mod.hold ? L("ให้โพสต์ขึ้นทันที", "Show posts right away") : L("ตรวจทุกโพสต์ก่อนขึ้น", "Check every post first"), act(mod.hold ? "unhold" : "hold")), b(L("ออกจากโหมดผู้ดูแล", "Sign out"), () => { keep(null); mod = null; modbox(); form(); feed() })),
    kf, line, el("p", {}, mod.queue.length ? L("โพสต์ที่รอตรวจหรือถูกแจ้ง", "Waiting or reported") + ` (${mod.queue.length})` : L("ไม่มีโพสต์รอตรวจ", "Nothing to check")),
    ...mod.queue.map(p => { const c = card({ ...p, mine: false }, p => el("div", { className: "does" }, ...judge(p))); c.querySelector(".who").append(L("ถูกแจ้ง ", "Reports: ") + p.reports); return c }));
};
const showMod = async () => { if (location.hash !== "#mod") return; if (key && !mod && (await admin("list")).error === "key") keep(null); modbox(); form(); feed(); $("mod").scrollIntoView({ block: "center" }); $("mod").querySelector("input")?.focus({ preventScroll: true }) };
addEventListener("hashchange", showMod);

const isDark = () => root.dataset.theme ? root.dataset.theme === "dark" : matchMedia("(prefers-color-scheme:dark)").matches;
const themeLabel = () => { const d = isDark(); $("theme").setAttribute("aria-label", L("โทนสี", "Colour theme")); document.querySelectorAll("#theme button").forEach(b => { const k = b.dataset.t === "dark"; b.setAttribute("aria-pressed", k === d); b.title = k ? L("โทนมืด", "Dark") : L("โทนสว่าง", "Light"); b.setAttribute("aria-label", b.title) }) };
const render = () => {
  root.lang = lang; document.title = L(TITLE, "IngUn Explorer community board"); nodes.forEach(n => n.textContent = L(TH, EN)[n.dataset.i]);
  $("lang").textContent = L("English", "ไทย"); $("lang").lang = L("en", "th"); themeLabel(); bars(); form(); feed(); if (!$("mod").hidden) modbox();
};
$("lang").onclick = () => { lang = L("en", "th"); store("lang", lang); render() };
document.querySelectorAll("#theme button").forEach(b => b.onclick = () => { root.dataset.theme = b.dataset.t; store("theme", b.dataset.t); themeLabel() });
matchMedia("(prefers-color-scheme:dark)").addEventListener("change", themeLabel);
$("more").onclick = () => load(posts.length);
render(); load(); showMod();
}
