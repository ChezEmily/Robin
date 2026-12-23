// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import zlib

/// No app, calendar, persistent preferences or pre-installed skins required.
@main
struct SkinPackTests {
    private static let slots = ["robin", "ginger", "stocking", "bell", "tree", "gift", "mug", "snowman", "cat"]
    private typealias Fields = [String: Any]

    private static func binary(_ fields: Fields) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
    }

    // Generate a small five-petal flower for each slot, without invoking a
    // graphics session, the application or the standalone Christmas project.
    private static func flower(_ index: Int, width: Int = 64, damage: Bool = false) -> Data {
        func big(_ n: Int) -> [UInt8] {
            withUnsafeBytes(of: UInt32(n).bigEndian) { Array($0) }
        }
        var png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        func chunk(_ tag: String, _ bytes: [UInt8]) {
            let data = Array(tag.utf8) + bytes
            png.append(contentsOf: big(bytes.count))
            png.append(contentsOf: data)
            png.append(contentsOf: big(Int(crc32(0, data, uInt(data.count)))))
        }
        chunk("IHDR", big(width) + big(64) + [8, 6, 0, 0, 0])
        let petal: [UInt8] = [UInt8(250 - index * 16), UInt8(112 + index * 15), 173, 255]
        var pixels = [UInt8]()
        for y in -32..<32 {
            pixels.append(0)
            for x in -32..<32 {
                let d = hypot(Double(y), Double(x))
                let r = 23 + 6 * sin(5 * atan2(Double(y), Double(x)) + Double(index))
                if d < 9 { pixels += [255, 234, 102, 255] }
                else if d < r { pixels += petal }
                else { pixels += [0, 0, 0, 0] }
            }
        }
        var count = compressBound(uLong(pixels.count))
        var compressed = [UInt8](repeating: 0, count: Int(count))
        let result = compress(&compressed, &count, pixels, uLong(pixels.count))
        precondition(result == Z_OK)
        if damage { compressed[0] = 0 }
        chunk("IDAT", Array(compressed.prefix(Int(count))))
        chunk("IEND", [])
        return png
    }

    private static func fixture(id: String = "sample") -> Fields {
        let entries = Array(slots.enumerated())
        return [
            "format": 1, "id": id, "version": "1.0.0", "nameZH": "春日", "nameEN": "Spring",
            "labelsZH": Dictionary(uniqueKeysWithValues: entries.map { ($1, "春花 \($0 + 1)") }),
            "labelsEN": Dictionary(uniqueKeysWithValues: entries.map { ($1, "Flower \($0 + 1)") }),
            "images": Dictionary(uniqueKeysWithValues: entries.map { ($1, flower($0)) }),
            "layered": false, "snowfall": false
        ]
    }

    private static func rejected(_ reason: String, _ action: () throws -> Void) {
        do {
            try action()
            fatalError("Accepted \(reason)")
        } catch let error as SkinPackError {
            precondition(!error.zh.isEmpty && !error.en.isEmpty)
        } catch { fatalError("Unexpected error \(error)") }
    }

    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--fixture", args[2].hasPrefix("/"), args[2].hasSuffix(".robinskin") {
            let file = URL(fileURLWithPath: args[2])
            try binary(fixture()).write(to: file, options: .atomic)
            let sample = try SkinPack.read(from: file)
            precondition(sample.id == "sample" && !sample.layered && !sample.snowfall && sample.images.count == 9)
            print("PASS standalone nine-sticker fixture")
            return
        }
        guard args.count == 2 else {
            fatalError("Usage: skins /path/to/skin.robinskin or skins --fixture /path/to/sample.robinskin")
        }
        let input = URL(fileURLWithPath: args[1])
        let pack = try SkinPack.read(from: input)
        precondition(pack.images.count == (pack.layered ? 15 : 9))
        precondition(Set(pack.labelsZH.keys) == Set(slots) && Set(pack.labelsEN.keys) == Set(slots))
        if pack.id == "christmas" {
            precondition(pack.layered && pack.snowfall && pack.images["cat-seat"]?.width == 464)
            precondition(pack.images["gift"]?.height == 164 && pack.images["lid"]?.height == 164)
        }
        print("PASS supplied skin, format, names, labels and decoded pixels")

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RobinSkinTests-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("Installed", isDirectory: true)
        let store = SkinStore(directory: folder)
        precondition(store.installed().isEmpty && !fm.fileExists(atPath: folder.path))
        let first = try store.install(from: input)
        let original = folder.appendingPathComponent(first.id + ".robinskin")
        let bytes = try Data(contentsOf: original)
        let candidate = root.appendingPathComponent("candidate.robinskin")
        let secondID = first.id == "flowers" ? "spring" : "flowers"
        let secondFields = fixture(id: secondID)
        var duplicate = secondFields
        duplicate["id"] = first.id
        duplicate["version"] = "2.0.0"
        try binary(duplicate).write(to: candidate)
        do {
            try store.install(from: candidate)
            fatalError("Replaced a matching ID")
        } catch SkinPackError.duplicate {}
        let unchanged = try Data(contentsOf: original)
        precondition(unchanged == bytes)
        let blocked = SkinStore(directory: root.appendingPathComponent("Skins", isDirectory: true))
        try fm.createDirectory(at: blocked.directory, withIntermediateDirectories: false)
        let collision = blocked.directory.appendingPathComponent(first.id + ".robinskin")
        func checkRecovery(_ entry: URL) throws {
            precondition(blocked.installed().isEmpty)
            do {
                try blocked.install(from: input)
                fatalError("Replaced an unlisted file")
            } catch let error as SkinPackError {
                guard case .occupied(let name) = error else { fatalError("Expected a recovery hint") }
                precondition(name == entry.lastPathComponent)
                for text in [error.zh, error.en] {
                    precondition(text.contains(name) && text.contains("Skins"))
                }
                precondition(error.zh.contains("打开数据文件夹") && error.zh.contains("备份") && error.zh.contains("移出"))
                precondition(error.en.contains("Open Data Folder") && error.en.contains("back up") && error.en.contains("move"))
            }
            let names = try fm.contentsOfDirectory(atPath: blocked.directory.path)
            precondition(names == [entry.lastPathComponent])
        }
        for existing in [Data("damaged".utf8), try binary(secondFields)] {
            try existing.write(to: collision)
            try checkRecovery(collision)
            let preserved = try Data(contentsOf: collision)
            precondition(preserved == existing)
            try fm.removeItem(at: collision)
        }
        let manual = blocked.directory.appendingPathComponent(first.id.uppercased() + ".robinskin")
        try bytes.write(to: manual)
        if fm.fileExists(atPath: collision.path) { try checkRecovery(manual) }
        try fm.removeItem(at: manual)
        // A link to a fully valid same-ID pack must never be followed as a duplicate.
        try fm.createSymbolicLink(at: collision, withDestinationURL: original)
        try checkRecovery(collision)
        let linkedPath = try fm.destinationOfSymbolicLink(atPath: collision.path)
        let stillOriginal = try Data(contentsOf: original)
        precondition(linkedPath == original.path && stillOriginal == bytes)
        try fm.moveItem(at: collision, to: root.appendingPathComponent("saved-link"))
        try blocked.install(from: input)
        precondition(blocked.installed().map(\.id) == [first.id])
        print("PASS duplicate vs damaged, mismatched and linked entries, bilingual recovery, retry after move")
        try binary(secondFields).write(to: candidate)
        let second = try store.install(from: candidate)
        try fm.removeItem(at: candidate)
        precondition(first.id == pack.id && second.id == secondID && second.images["cat"]?.width == 64)
        let reopened = SkinStore(directory: folder)
        precondition(Set(reopened.installed().map(\.id)) == [first.id, second.id])
        print("PASS non-overwriting installation, independent copies, two skins and restart")

        func reject(_ reason: String, _ data: Data) throws {
            try data.write(to: candidate, options: .atomic)
            rejected(reason) { try store.install(from: candidate) }
        }
        for (key, value): (String, Any) in [
            ("id", "../escape"), ("id", "a/b"), ("id", "A"), ("id", ""), ("id", String(repeating: "a", count: 49)),
            ("format", true), ("format", 1.0), ("format", 2), ("version", "1.2"), ("version", "1.2.3\n"),
            ("nameZH", "\n"), ("nameEN", "\u{202E}misleading"), ("labelsZH", ["cat": "Only one"]),
            ("nameEN", String(repeating: "a", count: 65)), ("snowfall", 1), ("layered", true),
            ("script", "unused"), ("url", "https://invalid.example/ignored")
        ] {
            var fields = secondFields
            fields[key] = value
            if key != "id" { fields["id"] = "candidate" }
            try reject("invalid \(key)", binary(fields))
        }
        try reject("oversize", Data(count: 4 * 1024 * 1024 + 1))
        try reject("empty", Data())
        try reject("truncated", Data(bytes.prefix(120)))
        try reject("XML", PropertyListSerialization.data(fromPropertyList: secondFields, format: .xml, options: 0))
        print("PASS size, binary format, exact keys, types, version, labels and safe identifier checks")

        var valid = flower(0)
        valid[32] ^= 1
        for image in [Data([0, 1]), valid, flower(0) + Data([0]), flower(0, width: 513),
                      flower(0, damage: true), Data(count: 1_048_577)] {
            var fields = secondFields
            var images = fields["images"] as! [String: Data]
            images["gift"] = image
            fields["id"] = "candidate"
            fields["images"] = images
            try reject("bad PNG", binary(fields))
        }
        if pack.layered {
            var fields = try PropertyListSerialization.propertyList(from: bytes, format: nil) as! Fields
            var images = fields["images"] as! [String: Data]
            images["lid"] = images["tree"]
            fields["id"] = "misaligned"
            fields["images"] = images
            try reject("misaligned lid", binary(fields))
        }
        precondition(Set(store.installed().map(\.id)) == [first.id, second.id])
        print("PASS PNG checksum, dimensions, payload, decompression and animated layer alignment")

        let external = root.appendingPathComponent("external.robinskin")
        try binary(fixture(id: "external")).write(to: external)
        let link = folder.appendingPathComponent("external.robinskin")
        try fm.createSymbolicLink(at: link, withDestinationURL: external)
        rejected("symlink input") { try store.install(from: link) }
        rejected("symlink target") { try store.remove(id: "external") }
        rejected("path traversal") { try store.remove(id: "../external") }
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        rejected("symlink store") { try SkinStore(directory: alias).install(from: external) }
        try bytes.write(to: folder.appendingPathComponent("wrong-id.robinskin"))
        try bytes.write(to: folder.appendingPathComponent(".interrupted.tmp"))
        try Data("unexpected".utf8).write(to: folder.appendingPathComponent("broken.robinskin"))
        precondition(Set(store.installed().map(\.id)) == [first.id, second.id])
        try reopened.remove(id: first.id)
        precondition(store.installed().map(\.id) == [second.id])
        try store.remove(id: second.id)
        precondition(store.installed().isEmpty && fm.fileExists(atPath: input.path) && fm.fileExists(atPath: external.path))
        print("PASS ignored corrupt, interrupted and mismatched installs, symlink isolation and targeted removal")
    }
}
