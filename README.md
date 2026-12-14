# Relay

A macOS menu-bar app that relays Outlook and Teams notifications to your phone through a Telegram bot.

Status: menu-bar skeleton with Telegram settings and a test message. Notification capture is not wired in yet (see the `Spike/` work on its own branch).

## Requirements

- macOS 26 (Tahoe) or later, for the Liquid Glass UI
- Xcode 26+ (Swift 6.2+)

## Build and run

```sh
scripts/build-app.sh          # builds App/build/Relay.app
open App/build/Relay.app
```

You can also open `App/Package.swift` in Xcode and run the `RelayApp` scheme, but the bundled `.app` is what you want day to day: it is menu-bar only (`LSUIElement`) and gets a stable bundle ID for Keychain and Accessibility permissions.

The script signs the app ad hoc. macOS ties Keychain access to the signature, so after a rebuild you may be asked once to allow Relay to read its saved token. Set `SIGN_IDENTITY` to a real signing identity to avoid that.

## Connect Telegram

Relay sends alerts through one shared Telegram bot run by the Relay server ([relay-backend](https://github.com/brkyurun/relay-backend)), so nobody needs their own bot. In Settings › Telegram, click **Connect Telegram**, then press **Start** in the chat that opens. Relay shows your Telegram name once it's connected. To disconnect, use **Disconnect** in Settings or send `/stop` to the bot.

The app stores only a device token in the login Keychain (service `com.brkyurun.relay`). The server address is kept out of this public repo: put it in `App/Support/server-url.local` (gitignored, one line) or set `RELAY_SERVER_URL`, and `scripts/build-app.sh` writes it into the built app. `App/Support/Info.plist` keeps a placeholder. See the [relay-backend](https://github.com/brkyurun/relay-backend) README to deploy the server.

## Settings

- **General:** Light / Dark / System theme (dark uses a deep navy tint), launch at login, the batch interval (how long Relay waits after a notification so follow-ups go out as one message; default 30s), and active hours (Relay only works inside this window while it's on; overnight windows are fine).
- **Telegram:** connect, send a test, or **Disconnect** (says goodbye in the chat, unregisters this Mac and turns relaying off).
- **Apps:** which apps to watch. Outlook and Teams are there by default; add any other app with **Add App…** and switch each on or off.

Alerts that can't be sent (not connected, or the server unreachable) are queued, kept across restarts, and sent once Telegram is connected again.

## Menu bar panel

- The switch at the top turns relaying on and off. While off, Relay does not read or queue any notifications, and the `>>` icon is dimmed and crossed out.
- The Telegram card shows which chat you're linked to, or a **Set Up** button.
- **Send Test**, **Settings**, and Quit.

## Layout

```
App/
  Package.swift
  Support/Info.plist
  Sources/RelayApp/
    RelayApp.swift                 app entry, MenuBarExtra
    AppState.swift                 settings, pairing, send() and the queue
    KeychainStore.swift            generic-password Keychain wrapper
    RelayClient.swift              Relay server API: pairing, status, send
    MenuPanel.swift                menu bar panel (Liquid Glass)
    SetupView.swift                settings window and Telegram setup
    GeneralSettings.swift          theme, login item, interval, active hours
    AppsSettings.swift             watched apps list
    ThemePicker.swift              glass segmented switch
    AppTheme.swift                 light / dark / system
    Theme.swift                    colors, glass card, backdrop
    SettingsWindowController.swift opens settings for a menu-bar-only app
    MenuBarIcon.swift              ">>" menu bar icon, drawn in code
scripts/build-app.sh               builds and signs Relay.app
scripts/make-icon.py               redraws App/Support/AppIcon.png and .icns (needs Pillow)
```

## Contributing

This repo is public, so every commit's email shows on GitHub. Commit with your GitHub noreply address and turn on the push check once per clone:

```sh
git config user.email "<id>+<login>@users.noreply.github.com"
git config core.hooksPath .githooks   # refuses pushes of commits with a personal email
```

