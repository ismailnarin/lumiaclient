import SwiftUI

struct SourceToolbarSection<Tag: Hashable & RawRepresentable>: View where Tag.RawValue == String {
    let title: String
    let options: [Tag]
    @Binding var selected: Tag
    var focused: FocusState<Tag?>.Binding

    var body: some View {
        HStack(spacing: 10) {
            titleBadge

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options, id: \.self) { option in
                        TVFocusablePressSurface(action: {
                            selected = option
                        }) { pressedFocused in
                            HStack(spacing: 8) {
                                if selected == option {
                                    Circle()
                                        .fill(Color.white.opacity(0.92))
                                        .frame(width: 5.5, height: 5.5)
                                }
                                Text(option.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.white)
                            }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .tvGlassCard(
                                    selected: selected == option,
                                    focused: focused.wrappedValue == option || pressedFocused,
                                    pressed: pressedFocused
                                )
                        }
                        .focused(focused, equals: option)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            }
        }
    }

    private var titleBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: iconName)
                .font(.caption2.weight(.semibold))
            Text(title)
                .font(.caption2.weight(.semibold))
        }
        .foregroundColor(.white.opacity(0.86))
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.08))
        .clipShape(Capsule())
        .frame(minWidth: 80, alignment: .leading)
    }

    private var iconName: String {
        switch title.lowercased() {
        case "filtre":
            return "line.3.horizontal.decrease.circle.fill"
        case "sıralama":
            return "arrow.up.arrow.down.circle.fill"
        case "dil":
            return "captions.bubble.fill"
        default:
            return "circle.grid.2x2.fill"
        }
    }
}

struct SourceToolbarContainer<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(PlayerDesignTokens.sectionBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(PlayerDesignTokens.sectionStroke, lineWidth: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.10), Color.clear, Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .padding(.horizontal, 2)
    }
}
