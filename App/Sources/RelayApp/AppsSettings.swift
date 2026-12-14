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
