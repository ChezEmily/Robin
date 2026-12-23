// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct AppearanceTests {
    @MainActor static func main() {
        let suite = "local.robin.test.appearance." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(0.42, forKey: "appearance.weekOpacity")
        defaults.set("preserve", forKey: "test.unrelated")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = MemoAppearance(defaults: defaults, skinDirectory: directory)
        precondition(settings.noteOpacity == 1 && settings.background == .cabin)
        var changes = 0
        settings.didChange = { changes += 1 }
        settings.noteOpacity = 0.78
        settings.noteOpacity = 0.78
        precondition(changes == 1)
        let photos = WeekBackground.photos
        precondition(photos.map(\.id) == ["A1","A2","B1","B2","C1","C2","D1","D2","E1","E2","F1","F2"])
        precondition(WeekBackground.solid.file == nil)
        let credits = WeekBackground.creditsText
        precondition(credits.contains("Tools/ReleaseArt") && credits.contains("GNU GPL"))
        let cabin = WeekBackground.cabin
        let original = CGSize(width: 6000, height: 4000)
        let grid = CGSize(width: 1071, height: 628)
        precondition(cabin.displayEdge(image: original, in: grid, scale: 1) == 1280)
        precondition(cabin.displayEdge(image: original, in: grid, scale: 2) == 2304)
        precondition(cabin.displayEdge(image: original, in: .zero, scale: 2) == 0)
        precondition(cabin.displayEdge(image: original, in: grid, scale: .infinity) == 0)
        precondition(cabin.decode(thumbnail: false, edge: 2304)?.width == 2304)
        for photo in photos {
            precondition(credits.contains(photo.id))
            guard let sample = photo.decode(thumbnail: true), let source = photo.decode(thumbnail: false) else {
                fatalError("Missing photo: " + photo.id)
            }
            precondition(sample.width < source.width && sample.height < source.height)
            let image = CGSize(width: source.width, height: source.height)
            for size in [CGSize(width: 1071, height: 628), CGSize(width: 767, height: 628),
                         CGSize(width: 480, height: 840), CGSize(width: 1960, height: 380)] {
                let scene = photo.scene.frame(image: image, in: size)
                let edge = photo.displayEdge(image: image, in: size, scale: 2)
                let cap = 2880
                let required = min(CGFloat(cap), max(scene.width, scene.height) * 2)
                precondition(CGFloat(edge) >= required && CGFloat(edge) < required + 256 && edge <= cap)
                precondition(scene.minX <= 0.01 && scene.minY <= 0.01)
                precondition(scene.maxX >= size.width-0.01 && scene.maxY >= size.height-0.01)
            }
        }
        print("PASS dynamic background resolution, zoom, crop, 1x/2x display and original detail caps")
        for option in WeekBackground.allCases {
            settings.background = option
            let restored = MemoAppearance(defaults: UserDefaults(suiteName: suite)!)
            precondition(restored.background == option && restored.noteOpacity == 0.78)
        }
        precondition(changes == 1)
        defaults.set("unknown", forKey: "appearance.weekBackground")
        precondition(MemoAppearance(defaults: defaults).background == .cabin)
        settings.background = .toronto
        settings.noteOpacity = -1
        precondition(settings.noteOpacity == 0.4)
        settings.noteOpacity = .nan
        precondition(settings.noteOpacity == 1 && settings.background == .toronto)
        defaults.set(false, forKey: "appearance.noteOpacity")
        let corrupted = MemoAppearance(defaults: defaults)
        precondition(corrupted.noteOpacity == 1 && corrupted.background == .toronto)
        precondition(defaults.string(forKey: "test.unrelated") == "preserve")
        let holiday = settings.skins
        precondition(!holiday.enabled && !holiday.sound && holiday.snow == 1 && holiday.music.playing == nil)
        holiday.enabled = true
        precondition(!holiday.enabled && holiday.packs.isEmpty && !FileManager.default.fileExists(atPath: directory.path))
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROBIN_TEST_SKIN_FILE"]!)
        try! holiday.install(from: file)
        let first = holiday.selectedPack!
        let labels = SkinTrack.all.map { holiday.label($0.id) }
        precondition(holiday.enabled && !holiday.sound && Set(labels).count == 9)
        AppLanguage.select(.english, defaults: defaults)
        precondition(SkinTrack.all.map { holiday.label($0.id) } == SkinTrack.all.map { first.labelsEN[$0.id]! })
        AppLanguage.select(.chinese, defaults: defaults)
        precondition(SkinTrack.all.map { holiday.label($0.id) } == SkinTrack.all.map { first.labelsZH[$0.id]! })
        print("PASS plain launch without installed skins, import, immediate activation and bilingual labels")
        holiday.sound = true
        holiday.snow = 2
        let reopened = MemoAppearance(defaults: UserDefaults(suiteName: suite)!, skinDirectory: directory)
        precondition(reopened.skins.enabled && reopened.skins.sound && reopened.skins.snow == 2)
        precondition(reopened.skins.music.playing == nil && reopened.background == .toronto)
        holiday.enabled = false
        holiday.snow = 0
        precondition(SkinSettings(defaults: defaults, directory: directory).snow == 0 && !SkinSettings(defaults: defaults, directory: directory).enabled)
        for (surface, size, total) in [(SkinSurface.note, CGSize(width: 372, height: 308), 6),
                                       (.note, CGSize(width: 788, height: 485), 6),
                                       (.window, CGSize(width: 470, height: 385), 6),
                                       (.week, CGSize(width: 900, height: 520), 9),
                                       (.week, CGSize(width: 1360, height: 820), 9)] {
            let icons = SkinPlacement.layout(in: size, surface: surface)
            precondition(icons.count == total && Set(icons.map { holiday.label($0.id) }).count == total)
            for icon in icons {
                precondition(CGRect(origin: .zero, size: size).contains(icon.frame), "Clipped \(icon.id) in \(size)")
                precondition(!icons.contains { $0.id != icon.id && $0.frame.contains(CGPoint(x: icon.frame.midX, y: icon.frame.midY)) })
                precondition(SkinTrack.track(icon.id) != nil)
                let layer = first.layered && icon.id == "cat" ? "cat-seat" : icon.id
                precondition(first.images[layer] != nil)
            }
        }
        var fields = try! PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as! [String: Any]
        fields["id"] = "another-demo"
        let second = directory.appendingPathComponent("fixture.robinskin")
        let bytes = try! PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        try! bytes.write(to: second)
        try! holiday.install(from: second)
        precondition(holiday.enabled && !holiday.sound && holiday.snow == 1 && holiday.packs.count == 2)
        holiday.select(first.id)
        precondition(holiday.sound && holiday.snow == 0 && holiday.selectedPack?.id == first.id)
        try! holiday.removeSelected()
        precondition(!holiday.enabled && holiday.packs.map(\.id) == ["another-demo"])
        try! holiday.removeSelected()
        precondition(!holiday.enabled && holiday.packs.isEmpty && FileManager.default.fileExists(atPath: file.path))
        try! holiday.install(from: file)
        precondition(!holiday.sound && holiday.snow == 1)
        try! FileManager.default.removeItem(at: directory.appendingPathComponent(first.id + ".robinskin"))
        let missing = SkinSettings(defaults: defaults, directory: directory)
        precondition(!missing.enabled && missing.packs.isEmpty)
        print("PASS independent settings, switching, removal, reinstall and missing-pack fallback")
        // Exercise screen coordinates on either side of the primary display.
        // No child target may cover any part of the calendar's content.
        for w in [CGFloat(900), 1050, 1360, 1920] {
            let win = CGRect(x: -1550, y: -139, width: w, height: 652)
            let content = CGRect(x: 0, y: 32, width: w, height: 620)
            for dx in [0, 15, 28, 35, 40, 72] {
                for dy in [0, 20, 37, 46, 54, 60, 76, 110] {
                    let screen = win.insetBy(dx: -CGFloat(dx), dy: -CGFloat(dy))
                    let trim = SkinWeekLayout(frame: win, visible: screen, titleHeight: 32)
                    let usable = CGRect(x: -CGFloat(dx), y: -CGFloat(dy), width: screen.width, height: screen.height)
                    precondition(trim.targets.count == 9)
                    for target in trim.targets {
                        let hit = target.hit
                        precondition(!hit.isEmpty && usable.contains(hit))
                        precondition(!hit.intersects(content))
                        precondition(!hit.intersects(CGRect(x: 0, y: 0, width: 120, height: 32)))
                        precondition(!trim.targets.contains { $0.icon.id != target.icon.id && $0.hit.intersects(hit) })
                        if dx == 0 && dy == 0 { precondition(target.tucked) }
                        if dx == 72 && dy == 110 { precondition(!target.tucked) }
                    }
                }
            }
        }
        print("PASS exterior and tucked week layouts across 192 screen/edge combinations")
        print("PASS Skin settings, quiet launch, 9 local music slots, layout and on-screen sticker locations")
        print("PASS 12 generated backgrounds, thumbnails, credits, focal crops, solid color, persistence and independent note opacity")
    }
}
