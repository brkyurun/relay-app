# Notification capture spike

Proves (or disproves) that an Outlook or Teams banner can be read on current macOS
through the Accessibility API, without Graph or any IT permission.

## Run

```sh
cd Spike
swift run NotifSpike            # prints Outlook/Teams banners
swift run NotifSpike --all      # prints every banner (handy to check the plumbing)
swift run NotifSpike --dump     # also prints the raw AX tree of each new banner
swift run NotifSpike --dump-now # prints NotificationCenter's whole AX tree once, then exits
```

Needs Xcode or the Command Line Tools (`xcode-select --install`).

## Before you test

1. **Accessibility**: the first run asks for it. Enable the terminal app you ran it from in
   System Settings > Privacy & Security > Accessibility, then run again.
2. **Notification settings** for Microsoft Outlook and Microsoft Teams in System Settings >
   Notifications: style "Banners" or "Alerts" (not "None"), Show previews "Always".
3. Turn Focus / Do Not Disturb off, or allow both apps through it.
4. Send yourself a Teams chat or an email from another device while the spike runs.

Banners only appear when the app isn't frontmost, so keep Teams/Outlook in the background.

## Unverified guesses

- Banners have subrole `AXNotificationCenterBanner` / `AXNotificationCenterAlert`.
  If not, the spike falls back to reading each NotificationCenter window whole.
- The app name shows up in the banner's description or text. If a banner prints under
  `--all` but not by default, this guess is wrong; `--dump` output will show where the name is.
