import SwiftUI

/// A Liquid Glass segmented switch. The selected option is a tinted glass
/// "thumb" that morphs from one segment to the next.
struct GlassSegmentedPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    let symbol: (Option) -> String
    var accessibilityLabel = ""

    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(options) { option in
                    segment(option)
                }
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private func segment(_ option: Option) -> some View {
        let isSelected = option == selection
        Button {
            withAnimation(.bouncy(duration: 0.35)) { selection = option }
        } label: {
            Label(title(option), systemImage: symbol(option))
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

/// Light / Dark / System switch.
struct ThemePicker: View {
    @Binding var selection: AppTheme

    var body: some View {
        GlassSegmentedPicker(
            options: AppTheme.allCases,
            selection: $selection,
            title: \.title,
            symbol: \.symbol,
            accessibilityLabel: "Theme"
        )
    }
}
