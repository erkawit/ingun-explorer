// Attacks and everyday use of the board API. Needs an empty test database, never the live one:
//   BOARD_URL=http://localhost:3999 BOARD_KEY=<admin key of that database> node --test supabase/tests/board.test.mjs
import test from "node:test";
import assert from "node:assert/strict";

const URL_ = process.env.BOARD_URL, KEY = process.env.BOARD_KEY;
let last = 0;
const ip = () => `10.0.${last >> 8}.${++last & 255}`;
const token = () => [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, "0")).join("");
const raw = (path, body, from = ip()) => fetch(URL_ + path, { method: "POST", headers: { "content-type": "application/json", "cf-connecting-ip": from }, body: JSON.stringify(body) });
const call = async (fn, body, from) => { const r = await raw("/rpc/board_" + fn, body, from); assert.equal(r.status, 200, await r.clone().text()); return r.json() };
let n = 0;
const post = (o = {}, from) => call("post", { p_token: token(), p_body: "ทดสอบโพสต์ " + ++n, ...o }, from);
const find = async (id, t) => (await call("list", { p_token: t ?? null })).posts.find(p => p.id === id);

test("post, reply, react and delete", async () => {
  const a = token(), b = token();
  const { post: p } = await post({ p_token: a, p_name: " สมชาย ", p_kind: "idea" });
  assert.equal(p.name, "สมชาย"); assert.equal(p.mine, true); assert.equal(p.status, "ok");
  const { post: r } = await post({ p_token: b, p_parent: p.id });
  assert.equal(r.kind, "idea");
  assert.deepEqual(await call("react", { p_token: b, p_id: p.id, p_kind: "heart", p_on: true }), { hearts: 1, likes: 0 });
  assert.deepEqual(await call("react", { p_token: b, p_id: p.id, p_kind: "heart", p_on: true }), { hearts: 1, likes: 0 });
  assert.deepEqual(await call("react", { p_token: b, p_id: p.id, p_kind: "like", p_on: true }), { hearts: 1, likes: 1 });
  assert.deepEqual(await call("react", { p_token: b, p_id: p.id, p_kind: "heart", p_on: false }), { hearts: 0, likes: 1 });
  const seen = await find(p.id, b);
  assert.equal(seen.mine, false); assert.equal(seen.liked, true); assert.equal(seen.replies.length, 1); assert.equal("author" in seen, false);
  assert.equal((await call("delete", { p_token: b, p_id: p.id })).error, "missing");
  assert.equal((await call("delete", { p_token: a, p_id: p.id })).ok, true);
  const gone = await find(p.id, a);
  assert.equal(gone.status, "gone"); assert.equal(gone.body, ""); assert.equal(gone.name, ""); assert.equal(gone.replies.length, 1);
  assert.equal((await post({ p_parent: p.id })).error, "missing");
});

test("tables, helpers and other schemas are out of reach", async () => {
  for (const p of ["/posts", "/settings", "/rpc/is_admin", "/rpc/net", "/rpc/allow"]) assert.equal((await raw(p, {})).status, 404, p);
  const r = await fetch(URL_ + "/settings", { headers: { "accept-profile": "board" } });
  assert.equal(r.status, 406);
});

test("bad input is refused", async () => {
  const no = async (o, code) => assert.equal((await post(o)).error, code, JSON.stringify(o).slice(0, 80));
  await no({ p_token: "x" }, "bad"); await no({ p_token: null }, "bad"); await no({ p_trap: "bot" }, "bad"); await no({ p_kind: "x" }, "bad"); await no({ p_kind: null }, "bad");
  await no({ p_body: " \n\u200b " }, "short"); await no({ p_body: null }, "short"); await no({ p_body: "ก".repeat(2001) }, "long"); await no({ p_body: "a".repeat(30000) }, "long"); await no({ p_name: "a".repeat(41) }, "long");
  await no({ p_body: "ดูที่ http://evil.test" }, "link"); await no({ p_body: "ซื้อที่ evil.shop เลย" }, "link"); await no({ p_name: "www.evil" }, "link");
  for (const x of ["Admin", "I n g U n", "แอดมิน ใจดี", "PlayCH"]) await no({ p_name: x }, "name");
  await no({ p_parent: 999999 }, "missing");
  const t = token(); await post({ p_token: t, p_body: "ข้อความเดียวกัน" }); await no({ p_token: t, p_body: "ข้อความเดียวกัน " }, "twice");
  assert.ok((await post({ p_body: "ข้อความเดียวกัน" })).post, "another person may write the same words");
});

test("ordinary technical wording is accepted", async () => {
  for (const b of ["รุ่น 1.0.1 เปิดไฟล์ report.pdf ไม่ได้", "Setup.exe แจ้งเตือน SmartScreen", "ย้าย photo.jpg จาก 192.168.1.20 ครับ"]) assert.equal((await post({ p_body: b })).post?.status, "ok", b);
});

test("text is stored as data and trick characters are removed", async () => {
  const evil = `<img src=x onerror=alert(1)>'; drop table board.posts;-- `;
  assert.equal((await post({ p_body: evil })).post.body, evil.trim());
  assert.equal((await post({ p_body: "ab\u202ecd\u0007 ก" + "็".repeat(50) })).post.body, "ab cd  ก" + "็".repeat(3));
  assert.equal((await post({ p_body: "บรรทัด\n\n\n\n\nห่าง" })).post.body, "บรรทัด\n\nห่าง");
});

test("gambling words wait for a moderator, visible only to the writer", async () => {
  const t = token(), { post: p } = await post({ p_token: t, p_body: "สล็อตแตกง่าย " + ++n });
  assert.equal(p.status, "held"); assert.equal(await find(p.id), undefined); assert.equal((await find(p.id, t)).status, "held");
});

test("rate limits: one network, even in parallel; IPv6 counts per /64", async () => {
  const from = ip(), all = await Promise.all(Array.from({ length: 20 }, () => post({}, from)));
  assert.equal(all.filter(r => r.post).length, 8); assert.equal(all.filter(r => r.error === "slow").length, 12);
  const v6 = []; for (let i = 0; i < 10; i++) v6.push(await post({}, "2001:db8:1:2::" + (i + 1)));
  assert.equal(v6.filter(r => r.post).length, 8);
});

test("three networks hide a post; one network can't; approval sticks", async () => {
  const { post: p } = await post(), from = ip();
  for (let i = 0; i < 5; i++) await call("report", { p_token: token(), p_id: p.id }, from);
  assert.ok(await find(p.id));
  for (let i = 0; i < 2; i++) await call("report", { p_token: token(), p_id: p.id });
  assert.equal(await find(p.id), undefined);
  const q = await call("admin", { p_key: KEY });
  assert.equal(q.queue.find(x => x.id === p.id).reports, 3);
  await call("admin", { p_key: KEY, p_do: "approve", p_id: p.id });
  for (let i = 0; i < 4; i++) await call("report", { p_token: token(), p_id: p.id });
  assert.ok(await find(p.id));
});

test("moderation needs the key", async () => {
  const { post: p } = await post();
  for (const k of [null, "", "wrong-key-000000", "' or 1=1 --aaaaaa"]) assert.equal((await call("admin", { p_key: k, p_do: "remove", p_id: p.id })).error, "key");
  assert.equal((await post({ p_key: "wrong-key-000000" })).error, "key");
  assert.ok(await find(p.id));
  const from = ip(); for (let i = 0; i < 10; i++) await call("admin", { p_key: "wrong-key-00000" + i }, from);
  assert.equal((await call("admin", { p_key: KEY }, from)).error, "key", "locked after ten wrong tries");
  const team = await post({ p_key: KEY, p_name: "x" }); assert.equal(team.post.team, true); assert.equal(team.post.name, "IngUn");
  await call("admin", { p_key: KEY, p_do: "remove", p_id: p.id }); assert.equal(await find(p.id), undefined);
});

test("moderator switches and key change", async () => {
  await call("admin", { p_key: KEY, p_do: "close" }); assert.equal((await post()).error, "closed"); await call("admin", { p_key: KEY, p_do: "open" });
  await call("admin", { p_key: KEY, p_do: "hold" }); assert.equal((await post()).post.status, "held"); await call("admin", { p_key: KEY, p_do: "unhold" });
  assert.equal((await call("admin", { p_key: KEY, p_do: "rekey", p_new: "short" })).error, "weak");
  const next = "another-key-98765"; await call("admin", { p_key: KEY, p_do: "rekey", p_new: next });
  assert.equal((await call("admin", { p_key: KEY })).error, "key"); await call("admin", { p_key: next, p_do: "rekey", p_new: KEY });
});

test("paging and sorting", async () => {
  for (let i = 0; i < 22; i++) await post();
  const a = await call("list", {}), b = await call("list", { p_skip: 20 });
  assert.equal(a.posts.length, 20); assert.equal(a.more, true); assert.ok(!b.posts.some(p => a.posts.some(q => q.id === p.id)));
  const t = (await call("list", { p_sort: "top" })).posts.map(p => p.hearts + p.likes); assert.deepEqual(t, [...t].sort((x, y) => y - x));
});
