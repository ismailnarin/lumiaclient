import Foundation

final class SubtitleFocusCoordinator<Tab: Hashable> {
    private(set) var lastFocusedTab: Tab?

    func remember(tab: Tab) {
        lastFocusedTab = tab
    }

    func restore(default fallback: Tab) -> Tab {
        lastFocusedTab ?? fallback
    }
}

