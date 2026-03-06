import SwiftUI
import UIKit

struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

struct PlayerDesignTokens {
    static let panelBackground = Color.black.opacity(0.48)
    static let panelStroke = Color.white.opacity(0.16)

    static let cardIdleBackground = Color.black.opacity(0.32)
    static let cardSelectedBackground = Color.white.opacity(0.11)
    static let cardFocusedBackground = Color.white.opacity(0.17)
    static let cardSelectedFocusedBackground = Color.white.opacity(0.22)

    static let cardIdleStroke = Color.white.opacity(0.12)
    static let cardSelectedStroke = Color.white.opacity(0.42)
    static let cardFocusedStroke = Color.white.opacity(0.92)

    static let sectionBackground = Color.black.opacity(0.38)
    static let sectionStroke = Color.white.opacity(0.15)
    static let accent = Color.white.opacity(0.92)

    static let cornerLarge: CGFloat = 20
    static let cornerMedium: CGFloat = 14
    static let focusScale: CGFloat = 1.008
    static let pressedScale: CGFloat = 0.997
}

struct TVGlassCard: ViewModifier {
    let selected: Bool
    let focused: Bool
    let pressed: Bool

    func body(content: Content) -> some View {
        let visualFocus = focused || pressed

        content
            .compositingGroup()
            .background(
                RoundedRectangle(cornerRadius: PlayerDesignTokens.cornerMedium, style: .continuous)
                    .fill(backgroundColor(focused: visualFocus))
            )
            .overlay(
                RoundedRectangle(cornerRadius: PlayerDesignTokens.cornerMedium, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(visualFocus ? 0.16 : (selected ? 0.10 : 0.06)),
                                Color.clear,
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: PlayerDesignTokens.cornerMedium, style: .continuous)
                    .stroke(borderColor(focused: visualFocus), lineWidth: borderWidth(focused: visualFocus))
            )
            .clipShape(RoundedRectangle(cornerRadius: PlayerDesignTokens.cornerMedium, style: .continuous))
            .shadow(color: shadowColor(focused: visualFocus), radius: visualFocus ? 14 : (selected ? 8 : 0), y: 8)
            .tvParallaxMotion(focused: visualFocus)
            .scaleEffect(pressed ? PlayerDesignTokens.pressedScale : 1.0)
            .animation(.easeOut(duration: 0.16), value: visualFocus)
            .animation(.easeOut(duration: 0.16), value: selected)
    }

    private func backgroundColor(focused: Bool) -> Color {
        switch (selected, focused) {
        case (true, true):
            return PlayerDesignTokens.cardSelectedFocusedBackground
        case (true, false):
            return PlayerDesignTokens.cardSelectedBackground
        case (false, true):
            return PlayerDesignTokens.cardFocusedBackground
        case (false, false):
            return PlayerDesignTokens.cardIdleBackground
        }
    }

    private func borderColor(focused: Bool) -> Color {
        if focused { return PlayerDesignTokens.cardFocusedStroke }
        if selected { return PlayerDesignTokens.cardSelectedStroke }
        return PlayerDesignTokens.cardIdleStroke
    }

    private func borderWidth(focused: Bool) -> CGFloat {
        if focused { return 2.2 }
        if selected { return 1.45 }
        return 1.0
    }

    private func shadowColor(focused: Bool) -> Color {
        if focused { return Color.white.opacity(0.22) }
        if selected { return Color.white.opacity(0.10) }
        return .clear
    }
}

struct TVParallaxMotion: ViewModifier {
    let focused: Bool
    var focusedScale: CGFloat = PlayerDesignTokens.focusScale
    var maxTilt: Double = 7.0
    var maxShift: CGFloat = 8

    @State private var tiltX: Double = 0
    @State private var tiltY: Double = 0
    @State private var shiftX: CGFloat = 0
    @State private var shiftY: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scaleEffect(focused ? focusedScale : 1.0)
            .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.7)
            .rotation3DEffect(.degrees(tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.7)
            .offset(x: shiftX, y: shiftY)
            .animation(.interactiveSpring(response: 0.26, dampingFraction: 0.86), value: focused)
            .overlay(
                TVRemotePanCapture(
                    isEnabled: focused,
                    onPanChanged: { normalized in
                        let nx = max(-1, min(1, normalized.x))
                        let ny = max(-1, min(1, normalized.y))

                        // Blend towards target to avoid jitter while swiping the Siri Remote surface.
                        tiltY = (tiltY * 0.55) + (Double(nx) * maxTilt * 0.45)
                        tiltX = (tiltX * 0.55) + (Double(-ny) * maxTilt * 0.45)
                        shiftX = (shiftX * 0.52) + (nx * maxShift * 0.48)
                        shiftY = (shiftY * 0.52) + (ny * maxShift * 0.7 * 0.48)
                    },
                    onPanEnded: {
                        withAnimation(.interactiveSpring(response: 0.26, dampingFraction: 0.86)) {
                            resetParallax()
                        }
                    }
                )
                .allowsHitTesting(focused)
            )
            .onChange(of: focused) { isFocused in
                if !isFocused {
                    withAnimation(.interactiveSpring(response: 0.26, dampingFraction: 0.86)) {
                        resetParallax()
                    }
                }
            }
    }

    private func resetParallax() {
        tiltX = 0
        tiltY = 0
        shiftX = 0
        shiftY = 0
    }
}

private struct TVRemotePanCapture: UIViewRepresentable {
    var isEnabled: Bool
    let onPanChanged: (CGPoint) -> Void // normalized in -1...1
    let onPanEnded: () -> Void

    func makeUIView(context: Context) -> PanCaptureView {
        let view = PanCaptureView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true
        view.onPanChanged = onPanChanged
        view.onPanEnded = onPanEnded
        view.isEnabled = isEnabled
        return view
    }

    func updateUIView(_ uiView: PanCaptureView, context: Context) {
        uiView.onPanChanged = onPanChanged
        uiView.onPanEnded = onPanEnded
        uiView.isEnabled = isEnabled
    }
}

private final class PanCaptureView: UIView {
    var onPanChanged: ((CGPoint) -> Void)?
    var onPanEnded: (() -> Void)?
    var isEnabled: Bool = true {
        didSet {
            panGesture.isEnabled = isEnabled
        }
    }

    private lazy var panGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        gesture.cancelsTouchesInView = false
        return gesture
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(panGesture)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        addGestureRecognizer(panGesture)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            guard bounds.width > 0, bounds.height > 0 else { return }
            let location = gesture.location(in: self)
            let nx = max(-1, min(1, ((location.x / bounds.width) - 0.5) * 2))
            let ny = max(-1, min(1, ((location.y / bounds.height) - 0.5) * 2))
            onPanChanged?(CGPoint(x: nx, y: ny))
        default:
            onPanEnded?()
        }
    }
}

extension View {
    func tvGlassCard(selected: Bool = false, focused: Bool, pressed: Bool = false) -> some View {
        modifier(TVGlassCard(selected: selected, focused: focused, pressed: pressed))
    }

    func tvParallaxMotion(
        focused: Bool,
        focusedScale: CGFloat = PlayerDesignTokens.focusScale,
        maxTilt: Double = 7.0,
        maxShift: CGFloat = 8
    ) -> some View {
        modifier(TVParallaxMotion(focused: focused, focusedScale: focusedScale, maxTilt: maxTilt, maxShift: maxShift))
    }
}

struct TVFocusablePressSurface<Label: View>: View {
    let action: () -> Void
    var onFocusChanged: ((Bool) -> Void)? = nil
    @ViewBuilder let label: (_ focused: Bool) -> Label
    @FocusState private var isFocused: Bool

    var body: some View {
        label(isFocused)
            .contentShape(Rectangle())
            .focusable(true)
            .focused($isFocused)
            .onLongPressGesture(minimumDuration: 0.01) {
                action()
            }
            .onChange(of: isFocused) { focused in
                onFocusChanged?(focused)
            }
    }
}

struct TVFocusablePressSurfaceTagged<Tag: Hashable, Label: View>: View {
    let tag: Tag
    let focused: FocusState<Tag?>.Binding
    let action: () -> Void
    var onFocusChanged: ((Bool) -> Void)? = nil
    @ViewBuilder let label: (_ focused: Bool) -> Label

    var body: some View {
        let isFocused = focused.wrappedValue == tag

        label(isFocused)
            .contentShape(Rectangle())
            .focusable(true)
            .focused(focused, equals: tag)
            .onLongPressGesture(minimumDuration: 0.01) {
                action()
            }
            .onChange(of: focused.wrappedValue == tag) { focusedNow in
                onFocusChanged?(focusedNow)
            }
    }
}
