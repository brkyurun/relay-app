import SwiftUI

enum Theme {
    static let accent = Color(red: 0.15, green: 0.45, blue: 0.95)
    static let telegram = Color(red: 0.16, green: 0.67, blue: 0.93)
}

/// Backdrop that gives the Liquid Glass surfaces something to refract.
/// Light: soft blue wash. Dark: a deep navy tint with dimmed blue glows.
struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            if dark {
                LinearGradient(
                    colors: [Color(red: 0.06, green: 0.09, blue: 0.20), Color(red: 0.04, green: 0.05, blue: 0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                LinearGradient(
                    colors: [Theme.telegram.opacity(0.35), Theme.accent.opacity(0.25), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            Circle()
                .fill(Theme.telegram.opacity(dark ? 0.22 : 0.35))
                .frame(width: 220)
                .blur(radius: 60)
                .offset(x: -120, y: -110)
            Circle()
                .fill(Color.indigo.opacity(dark ? 0.30 : 0.25))
                .frame(width: 200)
                .blur(radius: 70)
                .offset(x: 140, y: 120)
        }
        .ignoresSafeArea()
    }
}

/// A rounded Liquid Glass card.
struct GlassCard<Content: View>: View {
    var tint: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: .rect(cornerRadius: 18))
    }
}

/// Inline success / error line.
struct StatusLine: View {
    enum Kind { case success, failure, info }
    let kind: Kind
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var symbol: String {
        switch kind {
        case .success: "checkmark.circle.fill"
        case .failure: "exclamationmark.triangle.fill"
        case .info: "info.circle"
        }
    }

    private var color: Color {
        switch kind {
        case .success: .green
        case .failure: .red
        case .info: .secondary
        }
    }
}
