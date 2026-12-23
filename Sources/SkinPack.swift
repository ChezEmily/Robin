// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics
import ImageIO
import Darwin
import zlib

enum SkinPackError: Error, LocalizedError {
    case invalid, unsupported, image, duplicate, storage
    case occupied(String)
    var zh: String {
        switch self {
        case .invalid: return "皮肤包格式或大小有误，请选择完整的 .robinskin 文件。"
        case .unsupported: return "此皮肤包格式版本不受支持。"
        case .image: return "皮肤的贴纸缺失、损坏或尺寸有误。"
        case .duplicate: return "相同标识的皮肤已存在。若要替换，请先移除已安装的版本。"
        case .occupied(let file): return "同名文件无法载入。请选择「打开数据文件夹」，进入 Skins，先备份「\(file)」，再将它移出 Skins 后重试。若是链接，只移动链接本身。"
        case .storage: return "无法访问皮肤文件，请检查文件权限和可用空间。"
        }
    }
    var en: String {
        switch self {
        case .invalid: return "Invalid skin format or size. Choose a complete .robinskin file."
        case .unsupported: return "This skin format version is unsupported."
        case .image: return "A sticker is missing, damaged or the wrong size."
        case .duplicate: return "A skin with this ID already exists. Remove the installed version before replacing it."
        case .occupied(let file): return "An existing file can’t be loaded. Choose Open Data Folder, open Skins, back up “\(file)”, then move it out of Skins and try again. For a link, move only the link itself."
        case .storage: return "Couldn’t access the skin file. Check permissions and available space."
        }
    }
    var errorDescription: String? { Locale.preferredLanguages.first?.hasPrefix("zh") == true ? zh : en }
}

/// A v1 skin contains only text, format flags and raster pixels. No paths from
/// the manifest are ever resolved. Only the validated ID forms a filename.
struct SkinPack: Identifiable {
    let id: String
    let nameZH: String
    let nameEN: String
    let version: String
    let images: [String: CGImage]
    let labelsZH: [String: String]
    let labelsEN: [String: String]
    let layered: Bool
    let snowfall: Bool

    private static let slots: Set<String> = ["robin", "ginger", "stocking", "bell", "tree", "gift", "mug", "snowman", "cat"]
    private static let sizes: [String: (Int, Int)] = [
        "robin": (196, 204), "ginger": (172, 190), "stocking": (168, 192), "bell": (164, 158),
        "tree": (180, 224), "gift": (172, 164), "lid": (172, 164), "mug": (184, 188), "snowman": (192, 214),
        "cat-seat": (464, 360), "cat-head": (464, 360), "cat-grand": (464, 360), "cat-far": (464, 360),
        "cat-near": (464, 360), "cat-notes": (464, 360)
    ]
    private static let maxBytes = 4 * 1024 * 1024

    static func read(from file: URL) throws -> SkinPack {
        try decode(bytes(from: file))
    }

    fileprivate static func bytes(from file: URL) throws -> Data {
        guard file.isFileURL, file.pathExtension.lowercased() == "robinskin" else { throw SkinPackError.invalid }
        return try readFile(open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC))
    }

    fileprivate static func readFile(_ fd: Int32) throws -> Data {
        guard fd >= 0 else { throw SkinPackError.storage }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
              (40...maxBytes).contains(Int(s.st_size)),
              let bytes = try? input.read(upToCount: Int(s.st_size) + 1),
              bytes.count == s.st_size else { throw SkinPackError.invalid }
        return bytes
    }

    fileprivate static func validID(_ id: String) -> Bool {
        let lower = UInt8(ascii: "a")...UInt8(ascii: "z")
        let numbers = UInt8(ascii: "0")...UInt8(ascii: "9")
        return id.utf8.count <= 48 && id.utf8.first.map(lower.contains) == true &&
            id.utf8.allSatisfy { lower.contains($0) || numbers.contains($0) || $0 == 45 }
    }

    private static func validText(_ value: String) -> Bool {
        (1...64).contains(value.unicodeScalars.count) &&
        value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
        value.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil &&
        !value.contains("://")
    }

    fileprivate static func decode(_ bytes: Data) throws -> SkinPack {
        // Bound the binary plist's object table before Foundation parses it.
        guard bytes.starts(with: "bplist00".utf8), bytes.count >= 40 else { throw SkinPackError.invalid }
        let count = bytes.suffix(24).prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard (1...128).contains(count),
              let fields = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any],
              Set(fields.keys) == ["format", "id", "version", "nameZH", "nameEN", "images",
                                   "labelsZH", "labelsEN", "layered", "snowfall"],
              let format = fields["format"] as? NSNumber, CFGetTypeID(format) == CFNumberGetTypeID(),
              !CFNumberIsFloatType(format) else { throw SkinPackError.invalid }
        guard format == 1 else { throw SkinPackError.unsupported }
        guard let id = fields["id"] as? String, validID(id),
              let version = fields["version"] as? String, version.utf8.count <= 14,
              version.range(of: #"^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}\z"#, options: .regularExpression) != nil,
              let zh = fields["nameZH"] as? String, validText(zh),
              let en = fields["nameEN"] as? String, validText(en),
              let z = fields["labelsZH"] as? [String: String], Set(z.keys) == slots, z.values.allSatisfy(validText),
              let e = fields["labelsEN"] as? [String: String], Set(e.keys) == slots, e.values.allSatisfy(validText),
              let layered = fields["layered"] as? NSNumber, CFGetTypeID(layered) == CFBooleanGetTypeID(),
              let snow = fields["snowfall"] as? NSNumber, CFGetTypeID(snow) == CFBooleanGetTypeID()
        else { throw SkinPackError.invalid }
        let keys = layered.boolValue ? Set(sizes.keys) : slots
        guard let data = fields["images"] as? [String: Data], Set(data.keys) == keys else { throw SkinPackError.image }
        var images = [String: CGImage]()
        for (key, png) in data {
            images[key] = try decodePNG(png, size: layered.boolValue ? sizes[key] : nil)
        }
        return SkinPack(id: id, nameZH: zh, nameEN: en, version: version, images: images,
                        labelsZH: z, labelsEN: e, layered: layered.boolValue, snowfall: snow.boolValue)
    }

    // Restrict v1 to single-frame, non-interlaced 8-bit RGBA with no text,
    // embedded profiles or extra data. Validate dimensions before decompression.
    private static func decodePNG(_ data: Data, size: (Int, Int)?) throws -> CGImage {
        guard (57...1_048_576).contains(data.count),
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { throw SkinPackError.image }
        func number(_ start: Int) -> Int {
            data[start..<(start+4)].reduce(0) { $0 * 256 + Int($1) }
        }
        let width = number(16), height = number(20)
        guard (16...512).contains(width), (16...512).contains(height),
              size.map({ $0 == (width, height) }) ?? true,
              data[24...28].elementsEqual([8, 6, 0, 0, 0]) else { throw SkinPackError.image }
        var offset = 8, finished = false
        var compressed = Data()
        var colors = Set<String>()
        while offset + 12 <= data.count {
            let length = number(offset), end = offset + 8 + length
            guard end + 4 <= data.count else { throw SkinPackError.image }
            let tag = String(decoding: data[(offset+4)..<(offset+8)], as: UTF8.self)
            let checksum = data.withUnsafeBytes { buffer in
                crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress! + offset + 4, uInt(length + 4))
            }
            guard checksum == number(end), offset != 8 || tag == "IHDR" else { throw SkinPackError.image }
            switch tag {
            case "IHDR" where offset == 8 && length == 13: break
            case "sRGB", "gAMA", "cHRM":
                guard compressed.isEmpty, colors.insert(tag).inserted,
                      length == ["sRGB": 1, "gAMA": 4, "cHRM": 32][tag] else { throw SkinPackError.image }
            case "IDAT": compressed.append(data[(offset+8)..<end])
            case "IEND" where length == 0 && end + 4 == data.count: finished = true
            default: throw SkinPackError.image
            }
            offset = end + 4
        }
        guard finished, !compressed.isEmpty else { throw SkinPackError.image }
        // Some image decoders accept truncated streams. Check the exact row
        // count, each filter byte and the complete deflate stream first.
        let stride = width * 4 + 1
        var rows = Data(count: height * stride)
        var input = uLong(compressed.count), output = uLong(rows.count)
        let result = rows.withUnsafeMutableBytes { dest in
            compressed.withUnsafeBytes { src in
                uncompress2(dest.bindMemory(to: Bytef.self).baseAddress, &output,
                            src.bindMemory(to: Bytef.self).baseAddress, &input)
            }
        }
        guard result == Z_OK, output == rows.count, input == compressed.count,
              (0..<height).allSatisfy({ rows[$0 * stride] <= 4 }),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1, CGImageSourceGetType(source) as String? == "public.png",
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == width, image.height == height, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw SkinPackError.image }
        return image
    }
}

struct SkinStore {
    let directory: URL

    private func openDirectory(create: Bool) throws -> Int32 {
        guard directory.isFileURL else { throw SkinPackError.storage }
        if create {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch { throw SkinPackError.storage }
        }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SkinPackError.storage }
        return fd
    }

    private func installedPack(_ file: String, at base: Int32) -> SkinPack? {
        guard file.hasSuffix(".robinskin"), SkinPack.validID(String(file.dropLast(".robinskin".count))),
              let data = try? SkinPack.readFile(openat(base, file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)),
              let pack = try? SkinPack.decode(data), file == pack.id + ".robinskin" else { return nil }
        return pack
    }

    func installed() -> [SkinPack] {
        guard let base = try? openDirectory(create: false) else { return [] }
        defer { close(base) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.sorted().compactMap { file in
            autoreleasepool { installedPack(file, at: base) }
        }
    }

    @discardableResult
    func install(from source: URL) throws -> SkinPack {
        // Read exactly once. The checked bytes are also the installed bytes.
        let bytes = try SkinPack.bytes(from: source)
        let pack = try SkinPack.decode(bytes)
        let base = try openDirectory(create: true)
        defer { close(base) }
        let temporary = ".\(UUID().uuidString).tmp"
        let fd = openat(base, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw SkinPackError.storage }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close(); unlinkat(base, temporary, 0) }
        do {
            try file.write(contentsOf: bytes)
            try file.synchronize()
            // Ask supporting macOS volumes to flush hardware caches as well.
            _ = fcntl(fd, F_FULLFSYNC)
        } catch { throw SkinPackError.storage }
        // Same-directory exclusive rename leaves either a complete package
        // or an ignored temporary file. Concurrent imports cannot replace it.
        let destination = pack.id + ".robinskin"
        guard renameatx_np(base, temporary, base, destination, UInt32(RENAME_EXCL)) == 0 else {
            guard errno == EEXIST || errno == EISDIR else { throw SkinPackError.storage }
            // Only a loadable, listed package can be removed from the skin picker.
            // In either case leave the existing entry untouched.
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            if names.contains(destination) {
                if installedPack(destination, at: base) != nil { throw SkinPackError.duplicate }
                throw SkinPackError.occupied(destination)
            }
            // On a case-insensitive volume, a manually copied Christmas.robinskin
            // can block christmas.robinskin without passing the exact-name check.
            let actual = names.first { $0.lowercased() == destination }
            throw SkinPackError.occupied(actual ?? destination)
        }
        if fcntl(base, F_FULLFSYNC) == -1 { _ = fsync(base) }
        return pack
    }

    func remove(id: String) throws {
        guard SkinPack.validID(id) else { throw SkinPackError.invalid }
        let base = try openDirectory(create: false)
        defer { close(base) }
        let file = id + ".robinskin"
        var s = stat()
        guard fstatat(base, file, &s, AT_SYMLINK_NOFOLLOW) == 0, s.st_mode & S_IFMT == S_IFREG,
              unlinkat(base, file, 0) == 0 else { throw SkinPackError.storage }
        if fcntl(base, F_FULLFSYNC) == -1 { _ = fsync(base) }
    }
}
