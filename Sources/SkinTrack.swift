// SPDX-License-Identifier: GPL-3.0-only
/// Stable layout slots. Each pack supplies its own artwork and localized labels.
struct SkinTrack: Identifiable, Sendable, Equatable {
    let id: String
    static func track(_ id: String) -> Self? { all.first { $0.id == id } }
    static let all = ["cat", "stocking", "robin", "bell", "tree", "gift", "ginger", "snowman", "mug"]
        .map { SkinTrack(id: $0) }
}
