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

## Set up Telegram

Relay messages you through your own Telegram bot. Click the `>>` icon in the menu bar, then **Set Up** (or **Settings**), and follow the three steps:

1. **Create your bot.** Open [@BotFather](https://t.me/BotFather), send `/newbot`, and paste the token into Relay. Relay checks it with Telegram (`getMe`) and stores it in your login Keychain (service `com.brkyurun.relay`).
2. **Link your chat.** Press **Open @yourbot in Telegram**, then **Start** in Telegram. Relay waits for that message (`getUpdates`), saves your chat, and sends a confirmation. A bot can only message people who have started a chat with it, which is why this step is needed. You can also enter a chat ID by hand.
3. **Send a test** to check it reaches your phone.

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
    AppState.swift                 enabled flag, bot and chat, send()
    KeychainStore.swift            generic-password Keychain wrapper
    TelegramClient.swift           Bot API getMe, sendMessage, getUpdates
    MenuPanel.swift                menu bar panel (Liquid Glass)
    SetupView.swift                guided Telegram setup
    Theme.swift                    colors, glass card, backdrop
    SettingsWindowController.swift opens settings for a menu-bar-only app
    MenuBarIcon.swift              ">>" menu bar icon, drawn in code
scripts/build-app.sh               builds and signs Relay.app
scripts/make-icon.py               redraws App/Support/AppIcon.png and .icns (needs Pillow)
```
