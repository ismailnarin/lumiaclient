import Foundation

enum PlaybackRoute {
    case server
    case vlc
}

struct RoutePresentationPolicy {
    let title: String
    let subtitle: String
    let warning: String?

    static func message(for route: PlaybackRoute) -> RoutePresentationPolicy {
        switch route {
        case .server:
            return RoutePresentationPolicy(
                title: "Remote Server",
                subtitle: "Torrent indirme ve stream islemi Windows server tarafinda calisir.",
                warning: nil
            )
        case .vlc:
            return RoutePresentationPolicy(
                title: "VLC (Yerel)",
                subtitle: "Torrent stream islemi Apple TV uzerinde calisir.",
                warning: "DV/HDR dosyalarda renk sapmasi olabilir."
            )
        }
    }
}

protocol FocusRestorable {
    associatedtype FocusTarget: Hashable
    var initialFocusTarget: FocusTarget? { get }
    func restoreFocus()
}

protocol PlayerTelemetryLogging {
    @MainActor
    func logPlayerEvent(_ category: String, _ event: String, payload: [String: String])
}
