# Relay server

A Cloudflare Worker that lets every Relay user get alerts from one shared Telegram bot. It holds the bot token, pairs each Mac with a Telegram chat through a one-time code, and forwards that Mac's alerts to its chat. Alert text is forwarded and never stored.

## API

| Method and path | Auth | Purpose |
| --- | --- | --- |
| `POST /v1/devices` | none (rate limited per IP) | Create a device. Returns `token` (keep it secret), `code`, `link` (`t.me/<bot>?start=<code>`), `expiresAt` |
| `GET /v1/devices/me` | `Bearer <token>` | `{ paired, chatName }` |
| `POST /v1/devices/me/pairing` | `Bearer <token>` | New pairing code and link (to connect a different chat) |
| `POST /v1/send` | `Bearer <token>` | `{ "text": "…" }`, up to 4,000 characters. 409 if not paired, 410 if Telegram refused (the device is unpaired), 429 if rate limited |
| `DELETE /v1/devices/me` | `Bearer <token>` | Say goodbye in the chat and delete the device |
| `POST /telegram/webhook` | Telegram secret header | `/start <code>`, `/stop`, `/status` |
| `POST /admin/setup` | `Bearer <WEBHOOK_SECRET>` | Points the bot's webhook at this Worker and sets its commands |

Limits: one send per second and 30 per hour per device, 10 new devices per hour per IP, codes valid for 10 minutes.

## Deploy

Run these from this folder on a machine with Node 22+:

```sh
npm install
npx wrangler login                      # opens Cloudflare in your browser
npx wrangler d1 create relay            # copy the database_id into wrangler.jsonc
npm run db:init                         # create the tables
npx wrangler secret put BOT_TOKEN       # paste the shared bot's token from @BotFather
npx wrangler secret put WEBHOOK_SECRET  # paste a long random string, e.g. from: openssl rand -hex 32
npm run deploy                          # prints https://relay.<your-subdomain>.workers.dev
curl -X POST -H "Authorization: Bearer <WEBHOOK_SECRET>" https://relay.<your-subdomain>.workers.dev/admin/setup
```

Then set `RelayServerURL` in `App/Support/Info.plist` to the Worker's address and rebuild the app.

## Develop

```sh
npm test         # end-to-end tests with an in-memory database and a fake Telegram
npm run typecheck
```
