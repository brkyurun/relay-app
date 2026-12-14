// Minimal Telegram Bot API client for the Worker.

export class TelegramError extends Error {
  code: number;
  constructor(code: number, description: string) {
    super(description);
    this.code = code;
  }
}

export async function callTelegram<T>(token: string, method: string, body: Record<string, unknown>): Promise<T> {
  const res = await fetch(`https://api.telegram.org/bot${token}/${method}`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  const data = (await res.json().catch(() => null)) as
    | { ok: boolean; result?: T; error_code?: number; description?: string }
    | null;
  if (!data || !data.ok) {
    throw new TelegramError(data?.error_code ?? res.status, data?.description ?? "Telegram request failed");
  }
  return data.result as T;
}

export function sendMessage(token: string, chatId: number, text: string) {
  return callTelegram(token, "sendMessage", {
    chat_id: chatId,
    text,
    link_preview_options: { is_disabled: true },
  });
}

let cachedUsername: string | undefined;

/** The bot's @username, fetched once per isolate. */
export async function botUsername(token: string): Promise<string> {
  if (!cachedUsername) {
    const me = await callTelegram<{ username: string }>(token, "getMe", {});
    cachedUsername = me.username;
  }
  return cachedUsername;
}

export interface TgChat {
  id: number;
  type: string;
  title?: string;
  username?: string;
  first_name?: string;
  last_name?: string;
}

export interface TgUpdate {
  update_id: number;
  message?: { chat: TgChat; text?: string };
  my_chat_member?: { chat: TgChat; new_chat_member: { status: string } };
}

export function chatDisplayName(chat: TgChat): string {
  if (chat.title) return chat.title;
  const full = [chat.first_name, chat.last_name].filter(Boolean).join(" ");
  if (full) return full;
  return chat.username ? `@${chat.username}` : String(chat.id);
}
