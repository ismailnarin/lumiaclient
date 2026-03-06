import SwiftUI

struct ServerPlayerScreen: View {
    let magnetURI: String
    let mediaTitle: String
    let selectedSource: TorrentSource

    var body: some View {
        ServerPlayerViewHost(
            magnetURI: magnetURI,
            mediaTitle: mediaTitle,
            selectedSource: selectedSource
        )
    }
}

