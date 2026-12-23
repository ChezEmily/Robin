// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreGraphics
import ImageIO

// All coordinates are in logical points with the origin at the upper left.
struct Canvas {
    let ctx: CGContext
    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    init(width: Int, height: Int, scale: CGFloat) {
        let w = Int(CGFloat(width) * scale), h = Int(CGFloat(height) * scale)
        ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
    }

    func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: rgb, components: [CGFloat(hex >> 16) / 255, CGFloat(hex >> 8 & 255) / 255,
                                              CGFloat(hex & 255) / 255, alpha])!
    }
    func fill(_ path: CGPath, _ color: Int, _ alpha: CGFloat = 1) {
        ctx.setFillColor(ink(color, alpha))
        ctx.addPath(path)
        ctx.fillPath()
    }
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Int, _ alpha: CGFloat = 1) {
        ctx.setFillColor(ink(color, alpha))
        ctx.fill(CGRect(x: x, y: y, width: w, height: h))
    }
    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Int, _ alpha: CGFloat = 1) {
        ctx.setFillColor(ink(color, alpha))
        ctx.fillEllipse(in: CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r))
    }
    func polygon(_ points: [(CGFloat, CGFloat)], _ color: Int, _ alpha: CGFloat = 1) {
        let p = CGMutablePath()
        p.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        p.closeSubpath()
        fill(p, color, alpha)
    }
    func gradient(_ colors: [Int], from start: CGPoint, to end: CGPoint) {
        let gradient = CGGradient(colorsSpace: rgb, colors: colors.map { ink($0) } as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func save(_ url: URL) throws {
        try artworkPNG(ctx).write(to: url, options: .atomic)
    }
}

// ImageIO may add EXIF even to a brand new drawing. Export only PNG blocks
// describing the pixels, transparency and color, including inside the ICNS.
func artworkPNG(_ context: CGContext) throws -> Data {
    let buffer = NSMutableData()
    guard let image = context.makeImage(),
          let output = CGImageDestinationCreateWithData(buffer, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
    let png = buffer as Data
    let keep: Set<String> = ["IHDR","PLTE","tRNS","sRGB","iCCP","gAMA","cHRM","IDAT","IEND"]
    var result = Data(png.prefix(8))
    var offset = 8
    while offset + 12 <= png.count {
        let size = png[offset..<offset+4].reduce(0) { $0 * 256 + Int($1) }
        let end = offset + 12 + size
        guard end <= png.count else { throw CocoaError(.fileReadCorruptFile) }
        let tag = String(decoding: png[offset+4..<offset+8], as: UTF8.self)
        if keep.contains(tag) { result.append(png[offset..<end]) }
        if tag == "IEND" { return result }
        offset = end
    }
    throw CocoaError(.fileReadCorruptFile)
}
