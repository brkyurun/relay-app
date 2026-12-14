import SwiftUI

/// Appearance, startup, batching and active hours.
struct GeneralSettings: View {
    @EnvironmentObject private var state: AppState
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Theme").font(.headline)
                    ThemePicker(selection: $state.theme)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { on in
                            do {
                                try state.setLaunchAtLogin(on)
                                loginError = nil
                            } catch {
                                loginError = error.localizedDescription
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Launch at login").font(.headline)
                            Text("Start Relay automatically when you log in to your Mac.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    if let loginError { StatusLine(kind: .failure, text: loginError) }
                }
            }

            GlassCard {
                Toggle(isOn: $state.includePreviews) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include message previews").font(.headline)
                        Text("Off: alerts only say which app and who, like \"New Teams message from Alex\". On: the message text is sent too. Telegram bot chats aren't end-to-end encrypted, so check your employer's rules before turning this on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Batch interval").font(.headline)
                        Spacer()
                        Text(Self.format(seconds: state.batchDelay))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(state.batchDelay) },
                            set: { state.batchDelay = Int($0) }
                        ),
                        in: Double(AppState.batchDelayRange.lowerBound)...Double(AppState.batchDelayRange.upperBound),
                        step: 5
                    )
                    .tint(Theme.accent)
                    Text("After a notification, Relay waits this long so follow-up messages arrive as one Telegram message.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            GlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $state.activeHoursEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Active hours").font(.headline)
                            Text("Only relay during these hours, even if Relay is left on.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)

                    if state.activeHoursEnabled {
                        HStack(spacing: 12) {
                            DatePicker("From", selection: timeBinding(\.activeStart), displayedComponents: .hourAndMinute)
                            DatePicker("To", selection: timeBinding(\.activeEnd), displayedComponents: .hourAndMinute)
                            Spacer()
                        }
                        .datePickerStyle(.field)
                        Text(activeHoursSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .animation(.smooth, value: state.activeHoursEnabled)
    }

    private var activeHoursSummary: String {
        if state.activeStart == state.activeEnd { return "Start and end are the same, so Relay runs all day." }
        let overnight = state.activeEnd < state.activeStart ? " (overnight)" : ""
        return "Relay works from \(Self.clock(state.activeStart)) to \(Self.clock(state.activeEnd))\(overnight) while it's on."
    }

    private func timeBinding(_ keyPath: ReferenceWritableKeyPath<AppState, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = state[keyPath: keyPath]
                return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                state[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    static func format(seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : (seconds % 60 == 0 ? "\(seconds / 60)m" : "\(seconds / 60)m \(seconds % 60)s")
    }

    static func clock(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}
