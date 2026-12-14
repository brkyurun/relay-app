import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The list of apps whose notifications Relay forwards.
struct AppsSettings: View {
    @EnvironmentObject private var state: AppState
    @State private var addError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach($state.watchedApps) { $app in
                        AppRow(app: $app) { state.removeWatchedApp(app) }
                        if app.id != state.watchedApps.last?.id { Divider().opacity(0.4) }
                    }
                    if state.watchedApps.isEmpty {
                        Text("No apps yet. Relay won't forward anything until you add one.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                }
            }

            HStack {
                Button {
                    addApp()
                } label: {
                    Label("Add App…", systemImage: "plus")
                }
                .buttonStyle(.glass)
                if let addError { StatusLine(kind: .failure, text: addError) }
            }

            Text("Relay reads notification banners, so each app needs **Banners** turned on in System Settings › Notifications, with previews set to **Always**.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(
                            state.hasAccessibility ? "Accessibility allowed" : "Accessibility not allowed",
                            systemImage: state.hasAccessibility ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
                        )
                        .font(.headline)
                        .foregroundStyle(state.hasAccessibility ? .green : .orange)
                        Spacer()
                        if !state.hasAccessibility {
                            Button("Allow…") { state.requestAccessibility() }
                                .buttonStyle(.glassProminent)
                                .tint(.orange)
                        }
                    }
                    Text(state.hasAccessibility
                         ? "Relay reads banners only while it's on and inside your active hours."
                         : "Relay reads notification banners through Accessibility. Click Allow, then switch Relay on in System Settings › Privacy & Security › Accessibility.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Recently seen").font(.headline)
                    if state.recentBanners.isEmpty {
                        Text(state.isEnabled
                             ? "No notifications yet. New banners show up here, so you can check Relay picks them up."
                             : "Turn Relay on to start reading notifications.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(state.recentBanners) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.relayed ? "paperplane.fill" : "minus.circle")
                                .foregroundStyle(item.relayed ? Theme.telegram : .secondary)
                                .frame(width: 18)
                            Text(item.appName ?? "Other app")
                                .font(.callout.weight(.medium))
                            if let sender = item.sender {
                                Text(sender).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(item.relayed ? "relayed" : (item.appName == nil ? "not watched" : "skipped"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(item.date, style: .time)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .animation(.smooth, value: state.watchedApps)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let failed = panel.urls.filter { !state.addWatchedApp(at: $0) }
        addError = failed.isEmpty ? nil : "Couldn't read \(failed.map { $0.lastPathComponent }.joined(separator: ", "))."
    }
}

private struct AppRow: View {
    @Binding var app: WatchedApp
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.body.weight(.medium))
                Text(isInstalled ? app.bundleID : "Not installed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Watch \(app.name)", isOn: $app.isEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .tint(Theme.accent)
            Button(role: .destructive, action: onRemove) {
                Image(systemName: "minus.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Remove \(app.name)")
        }
        .padding(.vertical, 4)
    }

    private var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) }
    private var isInstalled: Bool { appURL != nil }

    private var icon: NSImage {
        if let url = appURL { return NSWorkspace.shared.icon(forFile: url.path) }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
