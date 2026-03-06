import SwiftUI

struct SourceButton: View {
    let source: TorrentSource
    let selected: Bool
    let focused: Bool
    let action: () -> Void
    let onServerAction: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            TVFocusablePressSurface(action: action) { pressedFocused in
                HStack(spacing: 24) {
                    qualityPill
                    hdrPill

                    VStack(alignment: .leading, spacing: 8) {
                        Text(cleanSourceName)
                            .font(.system(size: 25, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        Text(source.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white.opacity(0.68))
                            .lineLimit(2)

                        HStack(spacing: 14) {
                            metadataBadge(icon: "person.3.fill", text: source.seeders, color: .green)
                            metadataBadge(icon: "externaldrive.fill", text: source.displaySize, color: .white)

                            if selected {
                                metadataBadge(icon: "checkmark.circle.fill", text: "Son Seçim", color: .white)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .tvGlassCard(selected: selected, focused: focused || pressedFocused, pressed: pressedFocused)
                .animation(.easeOut(duration: 0.16), value: focused || pressedFocused || selected)
            }
            .frame(maxWidth: .infinity)
            .layoutPriority(0)

            TVFocusablePressSurface(action: onServerAction) { buttonFocused in
                VStack(spacing: 8) {
                    Image(systemName: "sparkles.tv.fill")
                        .font(.system(size: 22, weight: .bold))
                    Text("Remote")
                        .font(.caption.weight(.black))
                    Text("Server")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.white.opacity(0.86))
                }
                .foregroundColor(.white)
                .frame(width: 126, height: 118)
                .tvGlassCard(selected: false, focused: buttonFocused, pressed: false)
            }
            .fixedSize(horizontal: true, vertical: true)
            .layoutPriority(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cleanSourceName: String {
        if source.name.lowercased().contains("torrentio") {
            return "Torrentio"
        }
        return source.name
    }

    private var qualityPill: some View {
        Text(source.displayResolution)
            .font(.system(size: 24, weight: .black))
            .foregroundColor(qualityColor(for: source.displayResolution))
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(qualityColor(for: source.displayResolution).opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var hdrPill: some View {
        let hint = source.hdrHint
        return Text(hint.rawValue)
            .font(.system(size: 18, weight: .heavy))
            .foregroundColor(hdrColor(for: hint))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(hdrColor(for: hint).opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func metadataBadge(icon: String, text: String, color: Color, lineLimit: Int = 1) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
                .lineLimit(lineLimit)
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(color.opacity(0.95))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08))
        .clipShape(Capsule())
    }

    private func qualityColor(for res: String) -> Color {
        switch res {
        case "4K": return .white
        case "1080p": return .white.opacity(0.88)
        case "720p": return .white.opacity(0.78)
        default: return .white.opacity(0.64)
        }
    }

    private func hdrColor(for hint: HDRHint) -> Color {
        switch hint {
        case .dolbyVision: return .white.opacity(0.95)
        case .hdr: return .white.opacity(0.88)
        case .sdr: return .white.opacity(0.64)
        case .unknown: return .white.opacity(0.75)
        }
    }
}
