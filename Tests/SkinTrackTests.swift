// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main @MainActor
struct SkinTrackTests {
    static func main() {
        // IDs are also used as preference keys. Keep the settings order stable.
        let ids = ["cat", "stocking", "robin", "bell", "tree", "gift", "ginger", "snowman", "mug"]
        let tracks = SkinTrack.all
        precondition(tracks.map(\.id) == ids)
        precondition(ids.compactMap(SkinTrack.track) == tracks && SkinTrack.track("unknown") == nil)
        print("PASS nine stable sticker IDs and settings order")
    }
}
