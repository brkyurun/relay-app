# Relay

A macOS menu-bar app that relays Outlook and Teams notifications to your phone through a Telegram bot.

Status: menu-bar skeleton with Telegram settings and a test message. Notification capture is not wired in yet (see the `Spike/` work on its own branch).

## Requirements

- macOS 13 or later
- Xcode 15+ or the Swift 5.9+ command line tools

## Build and run

```sh
scripts/build-app.sh          # builds App/build/Relay.app
open App/build/Relay.app
```

You can also open `App/Package.swift` in Xcode and run the `RelayApp` scheme, but the bundled `.app` is what you want day to day: it is menu-bar only (`LSUIElement`) and gets a stable bundle ID for Keychain and Accessibility permissions.

The script signs the app ad hoc. macOS ties Keychain access to the signature, so after a rebuild you may be asked once to allow Relay to read its saved token. Set `SIGN_IDENTITY` to a real signing identity to avoid that.

## Set up Telegram

1. In Telegram, message [@BotFather](https://t.me/BotFather), send `/newbot`, and copy the token.
2. Send any message to your new bot (it can only message you after you message it first).
3. Click the `>>` icon in the menu bar, choose **Settings…**, paste the token, press **Find…** and pick your chat.
4. Press **Save & Send Test**. You should get a message on your phone.

The bot token is stored in your login Keychain (service `com.brkyurun.relay`). The chat ID is kept in user defaults.

## Menu

- **Relay Enabled**: when off, Relay does not read or queue any notifications. The `>>` icon is dimmed and crossed out while paused.
- **Send Test Message**: sends a test message to the configured chat.
- **Settings…** and **Quit Relay**.

## Layout

```
App/
  Package.swift
  Support/Info.plist
  Sources/RelayApp/
    RelayApp.swift                 app entry, MenuBarExtra
    AppState.swift                 enabled flag, chat ID, token access, send()
    KeychainStore.swift            generic-password Keychain wrapper
    TelegramClient.swift           Bot API sendMessage and getUpdates
    MenuContent.swift              menu items
    SettingsView.swift             settings form
    SettingsWindowController.swift opens settings for a menu-bar-only app
    MenuBarIcon.swift              ">>" menu bar icon, drawn in code
scripts/build-app.sh               builds and signs Relay.app
scripts/make-icon.py               redraws App/Support/AppIcon.png and .icns (needs Pillow)
```
