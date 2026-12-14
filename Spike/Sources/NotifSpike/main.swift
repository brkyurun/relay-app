// Spike: read Outlook / Teams notification banners via the Accessibility API.
//
// Banners are drawn by the NotificationCenter process (com.apple.notificationcenterui).
// We watch it with an AXObserver and also poll once a second as a fallback,
// then walk each banner's AX tree and print its text.
//
// GUESSES (unverified on real hardware, see README):
//  - banners carry subrole "AXNotificationCenterBanner" / "AXNotificationCenterAlert"
//  - the app name ("Microsoft Outlook", "Microsoft Teams") appears in the banner's
//    AXDescription or in one of its static texts
// Run with --dump to print the raw AX tree so these guesses can be checked.

import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)

let args = CommandLine.arguments
let showAll = args.contains("--all")      // print every banner, not just Outlook/Teams
let dumpTree = args.contains("--dump")    // print the raw AX tree of each new banner
let dumpNow = args.contains("--dump-now") // print the whole NotificationCenter tree once and exit
let targetKeywords = ["outlook", "teams"]
let ncBundleID = "com.apple.notificationcenterui"

// MARK: - AX helpers

func axValue(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success else { return nil }
    return value
}

func axString(_ el: AXUIElement, _ attr: String) -> String? {
    axValue(el, attr) as? String
}

func axChildren(_ el: AXUIElement) -> [AXUIElement] {
    (axValue(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}

func collectTexts(_ el: AXUIElement, depth: Int = 0, into out: inout [String]) {
    guard depth < 20 else { return }
    if axString(el, kAXRoleAttribute) == kAXStaticTextRole,
       let v = axString(el, kAXValueAttribute), !v.isEmpty {
        out.append(v)
    }
    for child in axChildren(el) { collectTexts(child, depth: depth + 1, into: &out) }
}

func findBanners(_ el: AXUIElement, depth: Int = 0, into out: inout [AXUIElement]) {
    guard depth < 20 else { return }
    if let sub = axString(el, kAXSubroleAttribute), sub.hasPrefix("AXNotificationCenter") {
        out.append(el)
        return
    }
    for child in axChildren(el) { findBanners(child, depth: depth + 1, into: &out) }
}

func dump(_ el: AXUIElement, depth: Int = 0) {
    guard depth < 20 else { return }
    let role = axString(el, kAXRoleAttribute) ?? "?"
    let sub = axString(el, kAXSubroleAttribute).map { "/\($0)" } ?? ""
    var parts = [role + sub]
    for a in ["AXIdentifier", kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
        if let s = axString(el, a), !s.isEmpty { parts.append("\(a)=\(s.debugDescription)") }
    }
    print(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
    for child in axChildren(el) { dump(child, depth: depth + 1) }
}

// MARK: - Scanner

final class Scanner {
    private var pid: pid_t = 0
    private var observer: AXObserver?
    private var seen: [String: Date] = [:]
    private let timestamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func attachIfNeeded() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: ncBundleID).first else {
            if pid != 0 { print("NotificationCenter process went away, waiting…") }
            pid = 0
            observer = nil
            return
        }
        if app.processIdentifier == pid { return }
        pid = app.processIdentifier
        observer = nil
        print("Watching NotificationCenter (pid \(pid))")

        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let scanner = Unmanaged<Scanner>.fromOpaque(refcon).takeUnretainedValue()
            // Give the banner a moment to fill in its text before reading it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { scanner.scan() }
        }
        var obs: AXObserver?
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else {
            print("Could not create AXObserver; relying on polling only")
            return
        }
        let appEl = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            let err = AXObserverAddNotification(obs, appEl, n as CFString, refcon)
            if err != .success { print("  (could not observe \(n): AXError \(err.rawValue))") }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
    }

    func scan() {
        attachIfNeeded()
        guard pid != 0 else { return }
        let appEl = AXUIElementCreateApplication(pid)
        let windows = (axValue(appEl, kAXWindowsAttribute) as? [AXUIElement]) ?? []

        var banners: [AXUIElement] = []
        for w in windows { findBanners(w, into: &banners) }
        // GUESS: if the subrole guess is wrong, fall back to treating each window as one banner.
        if banners.isEmpty { banners = windows }

        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 600 }

        for banner in banners {
            var texts: [String] = []
            collectTexts(banner, into: &texts)
            let desc = axString(banner, kAXDescriptionAttribute) ?? ""
            if texts.isEmpty && desc.isEmpty { continue }

            let fingerprint = ([desc] + texts).joined(separator: "|")
            if seen[fingerprint] != nil { continue }
            seen[fingerprint] = now

            let lower = fingerprint.lowercased()
            let source = targetKeywords.first { lower.contains($0) }
            guard source != nil || showAll else { continue }

            print("\n[\(timestamp.string(from: now))] banner from \(source.map { $0.capitalized } ?? "other app")")
            if !desc.isEmpty { print("  description: \(desc)") }
            for t in texts { print("  text: \(t)") }
            if dumpTree {
                print("  --- AX tree ---")
                dump(banner, depth: 1)
            }
        }
    }
}

// MARK: - Main

let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
if !AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary) {
    print("""
    Accessibility permission is missing.
    Open System Settings > Privacy & Security > Accessibility, enable the app you ran this from
    (Terminal, iTerm, VS Code…), then run this again.
    """)
    exit(1)
}

let scanner = Scanner()

if dumpNow {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: ncBundleID).first else {
        print("NotificationCenter is not running")
        exit(1)
    }
    let appEl = AXUIElementCreateApplication(app.processIdentifier)
    dump(appEl)
    exit(0)
}

print("Listening for \(showAll ? "all" : "Outlook/Teams") notification banners. Ctrl-C to stop.")
scanner.scan()
let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in scanner.scan() }
RunLoop.main.run()
