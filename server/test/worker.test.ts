// End-to-end tests of the Worker against an in-memory SQLite stand-in for D1
// and a fake Telegram API. Run: npm test (Node 22+).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.ts";

class Stmt {
  args: unknown[] = [];
  db: DatabaseSync;
  sql: string;
  constructor(db: DatabaseSync, sql: string) { this.db = db; this.sql = sql; }
  bind(...args: unknown[]) { this.args = args; return this; }
  async first<T>() { return (this.db.prepare(this.sql).get(...(this.args as any[])) ?? null) as T; }
  async all<T>() { return { results: this.db.prepare(this.sql).all(...(this.args as any[])) as T[] }; }
  async run() { const r = this.db.prepare(this.sql).run(...(this.args as any[])); return { meta: { changes: Number(r.changes) } }; }
}

function makeEnv() {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const DB = {
    prepare: (sql: string) => new Stmt(db, sql),
    batch: async (stmts: Stmt[]) => { const out = []; for (const s of stmts) out.push(await s.run()); return out; },
  };
  return { DB, BOT_TOKEN: "123:TEST", WEBHOOK_SECRET: "hook-secret", db } as any;
}

let sent: { chat_id: number; text: string }[] = [];
let blocked = new Set<number>();

beforeEach(() => {
  sent = [];
  blocked = new Set();
  globalThis.fetch = (async (url: string, init: RequestInit) => {
    const method = String(url).split("/").pop();
    const body = JSON.parse(String(init.body ?? "{}"));
    const ok = (result: unknown) => new Response(JSON.stringify({ ok: true, result }));
    if (method === "getMe") return ok({ id: 1, first_name: "Relay", username: "RelayTestBot" });
    if (method === "sendMessage") {
      if (blocked.has(body.chat_id)) {
        return new Response(JSON.stringify({ ok: false, error_code: 403, description: "Forbidden: bot was blocked by the user" }));
      }
      sent.push({ chat_id: body.chat_id, text: body.text });
      return ok({ message_id: sent.length });
    }
    return ok(true);
  }) as typeof fetch;
});

const req = (method: string, path: string, opts: { token?: string; body?: unknown; headers?: Record<string, string> } = {}) =>
  new Request(`https://relay.example.workers.dev${path}`, {
    method,
    headers: {
      "content-type": "application/json",
      "cf-connecting-ip": "203.0.113.7",
      ...(opts.token ? { authorization: `Bearer ${opts.token}` } : {}),
      ...opts.headers,
    },
    body: opts.body === undefined ? undefined : JSON.stringify(opts.body),
  });

const tgUpdate = (text: string, chatId = 42) =>
  req("POST", "/telegram/webhook", {
    headers: { "x-telegram-bot-api-secret-token": "hook-secret" },
    body: { update_id: 1, message: { chat: { id: chatId, type: "private", first_name: "Berkay" }, text } },
  });

async function pairedDevice(env: any, chatId = 42) {
  const created = await (await worker.fetch(req("POST", "/v1/devices"), env)).json() as any;
  await worker.fetch(tgUpdate(`/start ${created.code}`, chatId), env);
  return created;
}

test("pairing flow: create, start with code, status shows chat", async () => {
  const env = makeEnv();
  const res = await worker.fetch(req("POST", "/v1/devices"), env);
  assert.equal(res.status, 201);
  const d = await res.json() as any;
  assert.match(d.code, /^[A-Z2-9]{8}$/);
  assert.equal(d.link, `https://t.me/RelayTestBot?start=${d.code}`);

  let status = await (await worker.fetch(req("GET", "/v1/devices/me", { token: d.token }), env)).json() as any;
  assert.equal(status.paired, false);

  await worker.fetch(tgUpdate(`/start ${d.code}`), env);
  assert.match(sent.at(-1)!.text, /Connected/);

  status = await (await worker.fetch(req("GET", "/v1/devices/me", { token: d.token }), env)).json() as any;
  assert.deepEqual(status, { paired: true, chatName: "Berkay" });

  // Code is single use.
  await worker.fetch(tgUpdate(`/start ${d.code}`, 99), env);
  assert.match(sent.at(-1)!.text, /expired/);
});

test("send forwards text to the paired chat only", async () => {
  const env = makeEnv();
  const d = await pairedDevice(env);
  const res = await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "Teams: Ayşe wrote" } }), env);
  assert.equal(res.status, 200);
  assert.deepEqual(sent.at(-1), { chat_id: 42, text: "Teams: Ayşe wrote" });
});

test("send rejects bad tokens, unpaired devices, empty and long text", async () => {
  const env = makeEnv();
  const d = await (await worker.fetch(req("POST", "/v1/devices"), env)).json() as any;
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: `${d.deviceId}.wrongwrongwrongwrongwrong`, body: { text: "x" } }), env)).status, 401);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { body: { text: "x" } }), env)).status, 401);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "x" } }), env)).status, 409);
  await worker.fetch(tgUpdate(`/start ${d.code}`), env);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "  " } }), env)).status, 400);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "a".repeat(4001) } }), env)).status, 413);
});

test("rate limits: one per second and 30 per hour", async () => {
  const env = makeEnv();
  const d = await pairedDevice(env);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "1" } }), env)).status, 200);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "2" } }), env)).status, 429);
  const t = Math.floor(Date.now() / 1000);
  env.db.prepare("UPDATE devices SET last_send_at = ?").run(t - 10);
  for (let i = 0; i < 29; i++) env.db.prepare("INSERT INTO send_log VALUES (?, ?)").run(d.deviceId, t - 60);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "3" } }), env)).status, 429);
});

test("blocked bot unpairs the device with 410", async () => {
  const env = makeEnv();
  const d = await pairedDevice(env);
  blocked.add(42);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "hi" } }), env)).status, 410);
  const status = await (await worker.fetch(req("GET", "/v1/devices/me", { token: d.token }), env)).json() as any;
  assert.equal(status.paired, false);
});

test("re-pairing issues a fresh code", async () => {
  const env = makeEnv();
  const d = await pairedDevice(env);
  const again = await (await worker.fetch(req("POST", "/v1/devices/me/pairing", { token: d.token }), env)).json() as any;
  assert.notEqual(again.code, d.code);
  await worker.fetch(tgUpdate(`/start ${again.code}`, 77), env);
  await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "moved" } }), env);
  assert.equal(sent.at(-1)!.chat_id, 77);
});

test("/stop unpairs, DELETE says goodbye and removes the device", async () => {
  const env = makeEnv();
  const d = await pairedDevice(env);
  await worker.fetch(tgUpdate("/stop"), env);
  assert.match(sent.at(-1)!.text, /Disconnected your Mac/);
  assert.equal((await worker.fetch(req("POST", "/v1/send", { token: d.token, body: { text: "x" } }), env)).status, 409);

  const d2 = await pairedDevice(env);
  assert.equal((await worker.fetch(req("DELETE", "/v1/devices/me", { token: d2.token }), env)).status, 204);
  assert.match(sent.at(-1)!.text, /disconnected/);
  assert.equal((await worker.fetch(req("GET", "/v1/devices/me", { token: d2.token }), env)).status, 401);
});

test("webhook rejects a wrong secret; sign-ups are limited per IP", async () => {
  const env = makeEnv();
  const bad = req("POST", "/telegram/webhook", { headers: { "x-telegram-bot-api-secret-token": "nope" }, body: {} });
  assert.equal((await worker.fetch(bad, env)).status, 403);
  for (let i = 0; i < 10; i++) assert.equal((await worker.fetch(req("POST", "/v1/devices"), env)).status, 201);
  assert.equal((await worker.fetch(req("POST", "/v1/devices"), env)).status, 429);
});
