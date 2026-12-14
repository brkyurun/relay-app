import SwiftUI

/// A three-way Liquid Glass switch for Light / Dark / System. The selected
/// option is a glass "thumb" that morphs from one segment to the next.
struct ThemePicker: View {
    @Binding var selection: AppTheme
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(AppTheme.allCases) { theme in
                    segment(theme)
                }
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
    }

    @ViewBuilder
    private func segment(_ theme: AppTheme) -> some View {
        let isSelected = theme == selection
        Button {
            withAnimation(.bouncy(duration: 0.35)) { selection = theme }
        } label: {
            Label(theme.title, systemImage: theme.symbol)
                .font(.callout.weight(isSelected ? .semibold : .regular))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? .primary : .secondary)
        .background {
            if isSelected {
                Capsule()
                    .fill(.clear)
                    .glassEffect(.regular.tint(Theme.accent.opacity(0.35)).interactive(), in: .capsule)
                    .glassEffectID("thumb", in: glass)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
