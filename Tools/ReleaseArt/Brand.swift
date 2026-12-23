// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics
import ImageIO

private struct RobinMark {
    let art: Canvas
    private var ctx: CGContext { art.ctx }

    // A small drawing vocabulary keeps the contours in the same 1024-point
    // coordinate system at every icon size.
    private struct Outline {
        let path = CGMutablePath()
        init(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
        func curve(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: ax, y: ay), control2: CGPoint(x: bx, y: by))
        }
    }

    private func shade(_ path: CGPath, _ colors: [Int], _ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        art.gradient(colors, from: CGPoint(x: x, y: y), to: CGPoint(x: u, y: v))
        ctx.restoreGState()
    }

    private func stroke(_ path: CGPath, _ width: CGFloat, _ color: Int, _ opacity: CGFloat = 1) {
        ctx.setStrokeColor(art.ink(color, opacity))
        ctx.setLineWidth(width)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private func sparkle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: radius, y: radius)
        let p = Outline(0, -1)
        p.curve(0.12, -0.26, 0.22, -0.13, 0.90, 0)
        p.curve(0.22, 0.13, 0.12, 0.26, 0, 1)
        p.curve(-0.12, 0.26, -0.22, 0.13, -0.90, 0)
        p.curve(-0.22, -0.13, -0.12, -0.26, 0, -1)
        art.fill(p.path, 0xffffff, 0.94)
        ctx.restoreGState()
    }

    func icon(pixels: Int) {
        let unit = CGFloat(pixels) / 1024
        let tile = CGPath(roundedRect: CGRect(x: 94, y: 88, width: 836, height: 836),
                          cornerWidth: 192, cornerHeight: 192, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -14 * unit), blur: 24 * unit, color: art.ink(0x061f4c, 0.36))
        art.fill(tile, 0x388fe4)
        ctx.restoreGState()
        shade(tile, [0xa0f1ff, 0x4cb5f4, 0x2462d6], 280, 83, 618, 914)
        if pixels >= 64 { stroke(tile, 6, 0xffffff, 0.35) }
        if pixels >= 32 {
            sparkle(264, 282, 53)
            sparkle(337, 206, 24)
        }

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -23 * unit), blur: 22 * unit, color: art.ink(0x001f60, 0.28))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        bird(small: pixels <= 32)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func bird(small: Bool) {
        // Upturned bill and paired, slightly splayed tail feathers.
        let bill = Outline(731, 336)
        bill.line(871, 338)
        bill.curve(885, 339, 889, 350, 875, 358)
        bill.line(754, 425)
        shade(bill.path, [0xffec96, 0xff9922], 791, 340, 815, 394)
        art.polygon([(758, 379), (873, 358), (754, 425)], 0xea6a18)
        let tail = Outline(359, 579)
        tail.line(211, 773)
        tail.curve(198, 790, 213, 804, 235, 798)
        tail.line(439, 739)
        art.fill(tail.path, 0x142f63)
        let feather = Outline(354, 548)
        feather.line(154, 695)
        feather.curve(141, 705, 147, 722, 163, 722)
        feather.line(411, 704)
        shade(feather.path, [0x3a6392, 0x162f59], 181, 637, 254, 720)

        let body = Outline(311, 667)
        body.curve(264, 602, 276, 502, 350, 428)
        body.curve(376, 401, 388, 376, 399, 342)
        body.curve(434, 231, 533, 183, 632, 214)
        body.curve(726, 242, 766, 301, 778, 390)
        body.curve(794, 488, 822, 539, 784, 635)
        body.curve(750, 727, 658, 800, 549, 800)
        body.curve(450, 800, 368, 756, 311, 667)
        shade(body.path, [0xfffcf1, 0xfff6db, 0xb7e4f5], 659, 560, 495, 796)

        ctx.saveGState()
        ctx.addPath(body.path)
        ctx.clip()
        let cap = Outline(258, 166)
        cap.line(814, 166)
        cap.line(816, 417)
        cap.curve(686, 378, 586, 466, 490, 543)
        cap.curve(421, 615, 344, 685, 235, 697)
        shade(cap.path, [0x416c93, 0x193b68, 0x102c53], 438, 231, 471, 559)

        let bib = Outline(785, 301)
        bib.curve(682, 240, 560, 275, 517, 363)
        bib.curve(490, 415, 483, 463, 439, 509)
        bib.curve(484, 643, 668, 682, 795, 581)
        bib.line(860, 529)
        bib.line(823, 370)
        shade(bib.path, [0xffbe49, 0xff6a31, 0xef3739], 669, 277, 576, 643)
        if !small {
            let rim = Outline(402, 377)
            rim.curve(439, 231, 528, 189, 640, 225)
            stroke(rim.path, 19, 0xffffff, 0.16)
        }
        ctx.restoreGState()

        // The wing doubles as a check mark on the smallest home-screen icon.
        let wing = Outline(226, 673)
        wing.curve(277, 616, 251, 491, 374, 418)
        wing.curve(480, 356, 579, 416, 567, 519)
        wing.curve(552, 653, 387, 740, 238, 696)
        wing.curve(224, 692, 218, 683, 226, 673)
        shade(wing.path, [0x527dab, 0x234b79, 0x112c59], 400, 385, 447, 665)
        let tick = Outline(349, 552)
        tick.line(401, 602)
        tick.line(503, 484)
        stroke(tick.path, small ? 53 : 39, 0xfffcf4)

        art.circle(672, 354, 51, 0xffde91)
        art.circle(672, 354, 43, 0x101e3f)
        art.circle(661, 340, 13, 0xffffff)
        if !small { art.circle(688, 372, 6, 0x88c7ea) }
    }

    // At menu-bar scale a separate silhouette leaves a clear eye and wing.
    // Use alpha alone so AppKit can tint either state in light and dark modes.
    func menu(visible: Bool) {
        let p = Outline(1.3, 13.4)
        p.curve(2.7, 12.0, 3.1, 9.4, 5.2, 7.4)
        p.curve(6.6, 6.1, 6.9, 2.2, 10.9, 2.2)
        p.curve(13.0, 2.2, 14.0, 3.4, 14.6, 4.9)
        p.line(16.85, 5.3)
        p.line(14.75, 6.7)
        p.curve(15.7, 13.8, 10.1, 17.7, 5.1, 13.7)
        p.line(2.5, 15.5)
        p.line(3.1, 13.35)
        p.path.closeSubpath()
        if visible {
            art.fill(p.path, 0x000000)
            ctx.setBlendMode(.clear)
            let tick = Outline(6.1, 10)
            tick.line(7.65, 11.5)
            tick.line(10.7, 8.2)
            stroke(tick.path, 1.52, 0x000000)
            art.circle(11.65, 5.3, 1.02, 0x000000)
            ctx.setBlendMode(.normal)
        } else {
            stroke(p.path, 1.4, 0x000000)
            let eye = Outline(10.4, 5.2)
            eye.curve(10.9, 6.15, 12.0, 6.15, 12.55, 5.2)
            stroke(eye.path, 1.15, 0x000000)
        }
    }
}

// ICNS uses four-byte type codes and big-endian lengths including the header.
// Encode each PNG directly so generation also works in a sandbox, without
// temporary iconsets or external conversion tools.
private func iconChunk(_ tag: String, _ content: Data) -> Data {
    var chunk = Data(tag.utf8)
    var length = UInt32(content.count + 8).bigEndian
    withUnsafeBytes(of: &length) { chunk.append(contentsOf: $0) }
    chunk.append(content)
    return chunk
}

func renderBrand(in folder: URL) throws {
    let sizes = [(16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"),
                 (256, "ic08", "ic14"), (512, "ic09", "ic10")]
    var entries = Data()
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        for visible in [true, false] {
            let name = visible ? "RobinVisible" : "RobinHidden"
            let mark = RobinMark(art: Canvas(width: 18, height: 18, scale: CGFloat(scale)))
            mark.menu(visible: visible)
            try mark.art.save(folder.appendingPathComponent(name + suffix + ".png"))
        }
        for (size, standard, retina) in sizes {
            let pixels = size * scale
            let mark = RobinMark(art: Canvas(width: 1024, height: 1024, scale: CGFloat(pixels) / 1024))
            mark.icon(pixels: pixels)
            entries.append(iconChunk(scale == 1 ? standard : retina, try artworkPNG(mark.art.ctx)))
        }
    }
    let icon = iconChunk("icns", entries)
    guard let source = CGImageSourceCreateWithData(icon as CFData, nil),
          CGImageSourceGetCount(source) == sizes.count * 2 else { throw CocoaError(.fileReadCorruptFile) }
    var decoded: [Int] = []
    for i in 0..<CGImageSourceGetCount(source) {
        guard let image = CGImageSourceCreateImageAtIndex(source, i, nil), image.width == image.height
        else { throw CocoaError(.fileReadCorruptFile) }
        decoded.append(image.width)
    }
    guard decoded.sorted() == sizes.flatMap({ [$0.0, $0.0 * 2] }).sorted()
    else { throw CocoaError(.fileReadCorruptFile) }
    try icon.write(to: folder.appendingPathComponent("AppIcon.icns"), options: .atomic)
}
