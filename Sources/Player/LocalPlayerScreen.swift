import SwiftUI

struct LocalPlayerScreen: View {
    let magnetURI: String
    let mediaTitle: String
    let selectedSource: TorrentSource
    let playbackContext: PlaybackContext?

    var body: some View {
        PlayerViewHost(
            magnetURI: magnetURI,
            mediaTitle: mediaTitle,
            selectedSource: selectedSource,
            playbackContext: playbackContext
        )
    }
}

