// Relay server: pairs Macs running Relay with a Telegram chat through one shared
// bot, and forwards their alerts. The bot token never leaves this Worker.

import { botUsername, chatDisplayName, sendMessage, callTelegram, TelegramError, type TgUpdate } from "./telegram.ts";

export interface Env {
  DB: D1Database;
  BOT_TOKEN: string;
  WEBHOOK_SECRET: string;
}

const CODE_TTL = 10 * 60; // seconds
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no 0/O/1/I
const MAX_TEXT = 4000;
const SENDS_PER_HOUR = 30;
const DEVICES_PER_IP_PER_HOUR = 10;
const UNPAIRED_DEVICE_TTL = 24 * 60 * 60;

const now = () => Math.floor(Date.now() / 1000);

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

const error = (status: number, code: string, message: string) => json({ error: code, message }, status);

async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function randomBase64Url(bytes: number): string {
  const buf = crypto.getRandomValues(new Uint8Array(bytes));
  return btoa(String.fromCharCode(...buf)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function randomCode(length = 8): string {
  const buf = crypto.getRandomValues(new Uint8Array(length));
  return [...buf].map((b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join("");
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

interface DeviceRow {
  id: string;
  secret_hash: string;
  chat_id: number | null;
  chat_name: string | null;
  last_send_at: number | null;
}

/** Reads `Authorization: Bearer <deviceId>.<secret>` and returns the device, or null. */
async function authenticate(req: Request, env: Env): Promise<DeviceRow | null> {
  const header = req.headers.get("authorization") ?? "";
  const match = /^Bearer ([0-9a-f-]{36})\.([A-Za-z0-9_-]{20,})$/.exec(header);
  if (!match) return null;
  const [, id, secret] = match;
  const row = await env.DB.prepare(
    "SELECT id, secret_hash, chat_id, chat_name, last_send_at FROM devices WHERE id = ?",
  ).bind(id).first<DeviceRow>();
  if (!row) return null;
  return timingSafeEqual(row.secret_hash, await sha256(secret)) ? row : null;
}

async function newPairingCode(env: Env, deviceId: string) {
  const code = randomCode();
  const expiresAt = now() + CODE_TTL;
  await env.DB.batch([
    env.DB.prepare("DELETE FROM pairing_codes WHERE device_id = ?").bind(deviceId),
    env.DB.prepare("INSERT INTO pairing_codes (code, device_id, expires_at) VALUES (?, ?, ?)").bind(code, deviceId, expiresAt),
  ]);
  const username = await botUsername(env.BOT_TOKEN);
  return { code, expiresAt, botUsername: username, link: `https://t.me/${username}?start=${code}` };
}

// MARK: App endpoints

async function createDevice(req: Request, env: Env): Promise<Response> {
  const ipHash = await sha256(req.headers.get("cf-connecting-ip") ?? "unknown");
  const recent = await env.DB.prepare(
    "SELECT COUNT(*) AS n FROM devices WHERE created_ip = ? AND created_at > ?",
  ).bind(ipHash, now() - 3600).first<{ n: number }>();
  if ((recent?.n ?? 0) >= DEVICES_PER_IP_PER_HOUR) {
    return error(429, "rate_limited", "Too many new connections from this network. Try again in an hour.");
  }

  const id = crypto.randomUUID();
  const secret = randomBase64Url(32);
  await env.DB.prepare(
    "INSERT INTO devices (id, secret_hash, created_at, created_ip) VALUES (?, ?, ?, ?)",
  ).bind(id, await sha256(secret), now(), ipHash).run();

  const pairing = await newPairingCode(env, id);
  return json({ deviceId: id, secret, token: `${id}.${secret}`, ...pairing }, 201);
}

async function deviceStatus(device: DeviceRow): Promise<Response> {
  return json({ paired: device.chat_id !== null, chatName: device.chat_name });
}

async function repair(device: DeviceRow, env: Env): Promise<Response> {
  return json(await newPairingCode(env, device.id));
}

async function send(req: Request, device: DeviceRow, env: Env): Promise<Response> {
  if (device.chat_id === null) return error(409, "not_paired", "This Mac isn't connected to Telegram yet.");

  const body = (await req.json().catch(() => null)) as { text?: unknown } | null;
  const text = typeof body?.text === "string" ? body.text.trim() : "";
  if (!text) return error(400, "empty", "Message text is required.");
  if (text.length > MAX_TEXT) return error(413, "too_long", `Messages are limited to ${MAX_TEXT} characters.`);

  const t = now();
  if (device.last_send_at !== null && t - device.last_send_at < 1) {
    return error(429, "rate_limited", "Slow down: one message per second.");
  }
  const sent = await env.DB.prepare(
    "SELECT COUNT(*) AS n FROM send_log WHERE device_id = ? AND sent_at > ?",
  ).bind(device.id, t - 3600).first<{ n: number }>();
  if ((sent?.n ?? 0) >= SENDS_PER_HOUR) {
    return error(429, "rate_limited", `Limit of ${SENDS_PER_HOUR} messages an hour reached.`);
  }

  try {
    await sendMessage(env.BOT_TOKEN, device.chat_id, text);
  } catch (e) {
    if (e instanceof TelegramError && (e.code === 403 || e.code === 400)) {
      // The user blocked the bot or the chat is gone: unpair so the app can reconnect.
      await env.DB.prepare("UPDATE devices SET chat_id = NULL, chat_name = NULL WHERE id = ?").bind(device.id).run();
      return error(410, "unpaired", "Telegram refused the message (the bot may be blocked). Connect again.");
    }
    return error(502, "telegram_error", "Telegram is unavailable. Try again shortly.");
  }

  await env.DB.batch([
    env.DB.prepare("INSERT INTO send_log (device_id, sent_at) VALUES (?, ?)").bind(device.id, t),
    env.DB.prepare("UPDATE devices SET last_send_at = ? WHERE id = ?").bind(t, device.id),
  ]);
  return json({ ok: true });
}

async function deleteDevice(device: DeviceRow, env: Env): Promise<Response> {
  if (device.chat_id !== null) {
    await sendMessage(
      env.BOT_TOKEN,
      device.chat_id,
      "👋 Relay on your Mac has been disconnected. You won't get alerts from it until you connect again.",
    ).catch(() => {});
  }
  await env.DB.batch([
    env.DB.prepare("DELETE FROM pairing_codes WHERE device_id = ?").bind(device.id),
    env.DB.prepare("DELETE FROM send_log WHERE device_id = ?").bind(device.id),
    env.DB.prepare("DELETE FROM devices WHERE id = ?").bind(device.id),
  ]);
  return new Response(null, { status: 204 });
}

// MARK: Telegram webhook

async function handleUpdate(update: TgUpdate, env: Env): Promise<void> {
  // The user blocked the bot or left: forget every device paired with that chat.
  const member = update.my_chat_member;
  if (member && (member.new_chat_member.status === "kicked" || member.new_chat_member.status === "left")) {
    await env.DB.prepare("UPDATE devices SET chat_id = NULL, chat_name = NULL WHERE chat_id = ?").bind(member.chat.id).run();
    return;
  }

  const message = update.message;
  if (!message?.text || message.chat.type !== "private") return;
  const chat = message.chat;
  const [command, arg] = message.text.trim().split(/\s+/, 2);
  const reply = (text: string) => sendMessage(env.BOT_TOKEN, chat.id, text);

  switch (command.split("@")[0]) {
    case "/start": {
      if (!arg) {
        await reply("Hi! To connect, open Relay on your Mac and click Connect Telegram.");
        return;
      }
      const row = await env.DB.prepare(
        "SELECT device_id FROM pairing_codes WHERE code = ? AND expires_at > ?",
      ).bind(arg.toUpperCase(), now()).first<{ device_id: string }>();
      if (!row) {
        await reply("That link has expired. Click Connect Telegram in Relay on your Mac to get a new one.");
        return;
      }
      await env.DB.batch([
        env.DB.prepare("UPDATE devices SET chat_id = ?, chat_name = ? WHERE id = ?")
          .bind(chat.id, chatDisplayName(chat), row.device_id),
        env.DB.prepare("DELETE FROM pairing_codes WHERE device_id = ?").bind(row.device_id),
      ]);
      await reply("✅ Connected to Relay on your Mac. Outlook and Teams alerts will arrive here while Relay is on.");
      return;
    }
    case "/stop": {
      const res = await env.DB.prepare("UPDATE devices SET chat_id = NULL, chat_name = NULL WHERE chat_id = ?").bind(chat.id).run();
      const n = res.meta.changes ?? 0;
      await reply(n > 0
        ? `Disconnected ${n === 1 ? "your Mac" : `${n} Macs`}. You won't get alerts here until you connect again.`
        : "No Mac is connected to this chat.");
      return;
    }
    case "/status": {
      const row = await env.DB.prepare("SELECT COUNT(*) AS n FROM devices WHERE chat_id = ?").bind(chat.id).first<{ n: number }>();
      const n = row?.n ?? 0;
      await reply(n > 0 ? `${n === 1 ? "One Mac is" : `${n} Macs are`} connected to this chat.` : "No Mac is connected to this chat.");
      return;
    }
    default:
      await reply("I only send alerts from Relay. Commands: /status, /stop.");
  }
}

async function webhook(req: Request, env: Env): Promise<Response> {
  const given = req.headers.get("x-telegram-bot-api-secret-token") ?? "";
  if (!env.WEBHOOK_SECRET || !timingSafeEqual(given, env.WEBHOOK_SECRET)) return new Response("forbidden", { status: 403 });
  const update = (await req.json().catch(() => null)) as TgUpdate | null;
  if (update) {
    try {
      await handleUpdate(update, env);
    } catch (e) {
      console.error("webhook update failed", e instanceof Error ? e.message : e);
    }
  }
  return new Response("ok"); // Always 200 so Telegram doesn't retry forever.
}

/** One-time setup after deploy: points the bot's webhook here and sets its command list. */
async function setup(req: Request, env: Env): Promise<Response> {
  const auth = req.headers.get("authorization") ?? "";
  if (!env.WEBHOOK_SECRET || !timingSafeEqual(auth, `Bearer ${env.WEBHOOK_SECRET}`)) return new Response("forbidden", { status: 403 });
  const url = `${new URL(req.url).origin}/telegram/webhook`;
  await callTelegram(env.BOT_TOKEN, "setWebhook", {
    url,
    secret_token: env.WEBHOOK_SECRET,
    allowed_updates: ["message", "my_chat_member"],
    drop_pending_updates: true,
  });
  await callTelegram(env.BOT_TOKEN, "setMyCommands", {
    commands: [
      { command: "status", description: "Show which Macs are connected" },
      { command: "stop", description: "Disconnect every Mac from this chat" },
    ],
  });
  return json({ ok: true, webhook: url, bot: await botUsername(env.BOT_TOKEN) });
}

// MARK: Router

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const { pathname } = new URL(req.url);
    try {
      if (req.method === "POST" && pathname === "/telegram/webhook") return await webhook(req, env);
      if (req.method === "POST" && pathname === "/admin/setup") return await setup(req, env);
      if (req.method === "GET" && pathname === "/") return new Response("Relay server is running.");
      if (req.method === "POST" && pathname === "/v1/devices") return await createDevice(req, env);

      if (pathname === "/v1/devices/me" || pathname === "/v1/devices/me/pairing" || pathname === "/v1/send") {
        const device = await authenticate(req, env);
        if (!device) return error(401, "unauthorized", "Unknown or revoked device. Connect again.");
        if (req.method === "GET" && pathname === "/v1/devices/me") return await deviceStatus(device);
        if (req.method === "DELETE" && pathname === "/v1/devices/me") return await deleteDevice(device, env);
        if (req.method === "POST" && pathname === "/v1/devices/me/pairing") return await repair(device, env);
        if (req.method === "POST" && pathname === "/v1/send") return await send(req, device, env);
      }
      return error(404, "not_found", "Not found.");
    } catch (e) {
      console.error("request failed", pathname, e instanceof Error ? e.message : e);
      return error(500, "server_error", "Something went wrong on the Relay server.");
    }
  },

  async scheduled(_event: ScheduledController, env: Env): Promise<void> {
    const t = now();
    await env.DB.batch([
      env.DB.prepare("DELETE FROM pairing_codes WHERE expires_at < ?").bind(t),
      env.DB.prepare("DELETE FROM send_log WHERE sent_at < ?").bind(t - 3600),
      env.DB.prepare("DELETE FROM devices WHERE chat_id IS NULL AND created_at < ? AND last_send_at IS NULL").bind(t - UNPAIRED_DEVICE_TTL),
    ]);
  },
} satisfies ExportedHandler<Env>;
