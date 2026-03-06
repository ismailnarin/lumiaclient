import SwiftUI

struct ServerLoadingMetricLine: View {
    let progressText: String
    let rateText: String
    let seeders: Int
    let peers: Int
    let dynamicRange: String

    var body: some View {
        HStack(spacing: 12) {
            Text(progressText)
            Text("•")
            Text("Hiz \(rateText)")
            Text("•")
            Text("Seed \(seeders)")
            Text("•")
            Text("Peer \(peers)")
            Text("•")
            Text("DR \(dynamicRange)")
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(.white.opacity(0.82))
    }
}

