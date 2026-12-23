// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import ImageIO

/// The owner supplies a stable hit target and advances pulse on each press.
/// Only the drawing travels beyond the target, never its hit testing region.
struct SkinSticker: View {
    let pack: SkinPack?
    let id: String
    let pulse: Int
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    var body: some View {
        GeometryReader { geometry in
            if let start, !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                    picture(geometry.size, elapsed: max(0, clock.date.timeIntervalSince(start)))
                }
            } else {
                picture(geometry.size, elapsed: 0)
                    .brightness(start != nil ? 0.22 : 0)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        .shadow(color: playing ? .yellow.opacity(0.75) : .clear, radius: 6)
        .onChange(of: pulse) { _, value in start = value == 0 ? nil : Date() }
        .task(id: start) {
            guard let stamp = start else { return }
            let length = reduceMotion ? 0.36 : (id == "cat" ? 2.9 : 2.45)
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled, start == stamp { start = nil }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func picture(_ size: CGSize, elapsed: Double) -> some View {
        // Leave room for flying notes, the envelope, etc. only during playback.
        let margin: CGFloat = elapsed > 0 ? 120 : 0
        return Canvas { context, bounds in
            guard let pack, let sprite = pack.images[pack.layered && id == "cat" ? "cat-seat" : id] else { return }
            let width = Double(sprite.width) / 2, height = Double(sprite.height) / 2
            let scale = min(size.width / width, size.height / height)
            guard scale > 0 else { return }
            context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -width / 2, y: -height / 2)
            StickerDrawing(layers: pack.images, layered: pack.layered, context: context, w: width, h: height, t: elapsed).draw(id)
        }
        .frame(width: size.width + 2 * margin, height: size.height + 2 * margin)
        .position(x: size.width / 2, y: size.height / 2)
    }
}

private struct StickerDrawing {
    // Source artwork uses two pixels per drawing unit. All six cat layers
    // share a 232 x 180 coordinate system, so the piano stays put as she plays.
    let layers: [String: CGImage]
    let layered: Bool

    let context: GraphicsContext
    let w, h, t: Double
    private let gold = Color(red: 1, green: 0.84, blue: 0.44)
    private let peach = Color(red: 1, green: 0.62, blue: 0.57)

    private func phase(_ length: Double, delay: Double = 0) -> Double {
        min(1, max(0, (t - delay) / length))
    }

    // Smooth interpolation between the extrema in the approved motion study.
    private func tween(_ u: Double, _ values: [Double]) -> Double {
        let p = u * Double(values.count - 1)
        let i = min(values.count - 2, Int(p))
        let x = p - Double(i)
        return values[i] + (values[i + 1] - values[i]) * x * x * (3 - 2 * x)
    }

    private func sprite(_ name: String, x: Double = 0, y: Double = 0,
                        angle: Double = 0, scale: Double = 1, pivot: CGPoint? = nil) {
        guard let image = layers[name] else { return }
        let anchor = pivot ?? CGPoint(x: w / 2, y: h / 2)
        var g = context
        g.translateBy(x: anchor.x + x, y: anchor.y + y)
        g.rotate(by: .degrees(angle))
        g.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: -anchor.x, y: -anchor.y, width: w, height: h)
        g.draw(Image(decorative: image, scale: 2), in: rect)
    }

    private func symbol(_ name: String, x: Double, y: Double, size: Double,
                        color: Color, alpha: Double, angle: Double = 0) {
        guard alpha > 0.001 else { return }
        var g = context
        g.translateBy(x: x, y: y)
        g.rotate(by: .degrees(angle))
        g.opacity = alpha
        var image = g.resolve(Image(systemName: name).resizable().renderingMode(.template))
        image.shading = .color(color)
        g.draw(image, in: CGRect(x: -size/2, y: -size/2, width: size, height: size))
    }

    func draw(_ id: String) {
        if !layered {
            let u = phase(1.2)
            let wave = sin(4 * .pi * u) * (1 - u)
            sprite(id, y: -h * 0.12 * abs(wave), angle: 15 * wave, scale: 1 + 0.09 * abs(wave))
            return
        }
        switch id {
        case "cat":
            piano()
        case "stocking":
            sprite(id, angle: tween(phase(0.97), [0,17,-14,16,-9,7,0]), pivot: CGPoint(x: 55, y: 18))
            if t > 0 { candies() }
        case "ginger":
            let u = phase(1.11)
            sprite(id, x: -36 * sin(.pi * u), y: -43 * sin(.pi * u),
                   angle: tween(u, [0,0,-170,-360,-360]), scale: tween(u, [1,0.88,1,0.91,1]))
            if t > 0 { sparkle(circle: true) }
        case "mug":
            let u = phase(1.05)
            sprite(id, y: -7 * sin(.pi * u), angle: tween(u, [0,-8,6,0]))
            for i in 0..<5 {
                let p = phase(1.46, delay: Double(i) * 0.22)
                let sign = i.isMultiple(of: 2) ? -1.0 : 1.0
                symbol("heart.fill", x: 55 + sign * 17 * cos(p * 8), y: 31 - 130 * p,
                       size: 15 + Double(i) * 3, color: sign > 0 ? gold : peach,
                       alpha: sin(p * .pi), angle: 15 * sin(7 * p))
            }
        case "robin":
            delivery()
        case "tree":
            let u = phase(1.2)
            sprite(id, angle: tween(u, [0,-5,3,0]), scale: tween(u, [1,1.15,1.08,1]),
                   pivot: CGPoint(x: 44, y: 106))
            if t > 0 {
                sparkle(circle: false)
                let glow = sin(.pi * phase(2.34))
                symbol("star.fill", x: 44, y: 12, size: 26 + 21 * glow, color: .yellow, alpha: 0.8 * glow)
            }
        case "gift":
            sprite(id)
            let u = phase(1.49)
            sprite("lid", x: tween(u, [0,8,11,14,0]), y: tween(u, [0,-56,-54,-42,0]),
                   angle: tween(u, [0,26,24,19,0]), pivot: CGPoint(x: 65, y: 33))
            if t > 0 { confetti() }
        case "bell":
            sprite(id, angle: tween(phase(1.58), [0,24,-23,20,-16,11,-7,4,0]), pivot: CGPoint(x: 41, y: 12))
            for i in 0..<3 {
                let u = phase(1.08, delay: 0.15 + Double(i) * 0.32)
                guard u > 0 && u < 1 else { continue }
                let r = 21 + 84 * u
                let ring = Path(ellipseIn: CGRect(x: w/2-r, y: h*0.6-r, width: 2*r, height: 2*r))
                context.stroke(ring, with: .color(gold.opacity(sin(.pi * u))), lineWidth: 3)
            }
        case "snowman":
            let a = tween(phase(1.72), [0,-15,12,-9,8,-3,1,0])
            sprite(id, y: -abs(a) * 0.7, angle: a, pivot: CGPoint(x: 48, y: 92))
        default: break
        }
    }

    private func piano() {
        sprite("cat-seat")
        sprite("cat-head", angle: tween(phase(1.94), [0,5,-2,6,-3,4,-1,0]), pivot: CGPoint(x: 60, y: 78))
        sprite("cat-grand")
        for hand in 0..<2 {
            let far = hand == 1
            let start = 0.224 * Double(hand)
            let cycle = (t - start).truncatingRemainder(dividingBy: 0.448)
            let active = t >= start && t < start + 4 * 0.448
            let u = active ? min(1, cycle / 0.354) : 0
            let press = active ? min(1, max(0, (cycle - 0.194) / 0.242)) : 0
            if press > 0 {
                var g = context
                g.concatenate(CGAffineTransform(a: 1, b: 0.19, c: -0.62, d: 0.84, tx: 88, ty: 87))
                let key = Path(CGRect(x: far ? 29 : 15, y: 11, width: 5, height: 10))
                g.fill(key, with: .color(gold.opacity(sin(.pi * press))))
            }
            sprite(far ? "cat-far" : "cat-near", angle: tween(u, [0,-16,3,0]),
                   pivot: far ? CGPoint(x: 81, y: 93) : CGPoint(x: 52, y: 98))
        }
        sprite("cat-notes")
        for i in 0..<8 {
            let u = phase(1.06, delay: 0.196 + 0.224 * Double(i))
            let dx = (i.isMultiple(of: 2) ? -1.0 : 1.0) * (15 + u * (52 + Double(i) * 4))
            symbol("music.note",
                   x: 159 + dx, y: 19 - u * 145, size: 28, color: dx < 0 ? gold : peach,
                   alpha: sin(.pi * u), angle: 12 * cos(6 * u))
        }
    }

    private func delivery() {
        let u = phase(1.55)
        sprite("robin", x: tween(u, [0,0,77,144,86,0,0]), y: tween(u, [0,5,-13,3,-15,2,0]),
               angle: tween(u, [0,-7,11,6,-11,-4,0]))
        let p = phase(1.47, delay: 0.58)
        symbol("envelope.fill", x: 176-63*p, y: 65+90*p, size: 46, color: gold,
               alpha: sin(.pi*p), angle: 14*cos(p*7))
        for i in 0..<6 {
            let q = phase(0.65, delay: 0.18 + Double(i) * 0.08)
            symbol("sparkle", x: 63+Double(i)*22, y: 66-36*q, size: 19, color: gold,
                   alpha: sin(.pi*q), angle: 60*q)
        }
    }

    private func sparkle(circle: Bool) {
        for i in 0..<12 {
            let u = phase(1.05, delay: (circle ? 0.56 : 0.08) + Double(i) * 0.027)
            guard u > 0 && u < 1 else { continue }
            let radians = (circle ? Double(i)/6 : 1.1 + Double(i)/14) * .pi
            let distance = (circle ? 95.0 : 124.0) * u
            symbol("star.fill", x: w/2 + distance*cos(radians), y: h*0.37 + distance*sin(radians),
                   size: 13 + Double(i % 4), color: i.isMultiple(of: 2) ? gold : .white,
                   alpha: sin(.pi*u), angle: u*185)
        }
    }

    private func confetti() {
        let colors: [Color] = [peach, gold, .mint, .white]
        for i in 0..<26 {
            let u = phase(1.1 + 0.05 * Double(i%7), delay: 0.18 + Double(i) * 0.01)
            guard u > 0 && u < 1 else { continue }
            let vx = Double(i * 143 % 303) - 151
            let vy = 140 + Double(i * 67 % 174)
            var g = context
            g.translateBy(x: w/2 + vx*u, y: 38 - vy*u + 236*u*u)
            g.rotate(by: .degrees(286*u + 28*Double(i)))
            g.opacity = sin(.pi * u)
            g.fill(Path(roundedRect: CGRect(x: -6, y: -4, width: 12, height: 8), cornerRadius: 2),
                   with: .color(colors[i%4]))
        }
    }

    private func candies() {
        let colors: [Color] = [.red, .green, .orange]
        for i in 0..<10 {
            let u = phase(1.05 + 0.012 * Double(i), delay: 0.145 + 0.07 * Double(i))
            guard u > 0 && u < 1 else { continue }
            let direction = i.isMultiple(of: 2) ? 1.0 : -1.0
            let dx = direction * (47 + Double(i * 43 % 87))
            var g = context
            g.translateBy(x: 42 + dx*u, y: 35 - 171*u + 318*u*u)
            g.rotate(by: .degrees(u*dx*3))
            g.opacity = min(1, min(u*8, (1-u)*4))
            for side in [-1.0, 1.0] {
                let wing = Path { p in
                    p.move(to: CGPoint(x: side*6, y: 0))
                    p.addLine(to: CGPoint(x: side*16, y: -7))
                    p.addLine(to: CGPoint(x: side*16, y: 7))
                    p.closeSubpath()
                }
                g.fill(wing, with: .color(colors[i%3]))
            }
            g.fill(Path(ellipseIn: CGRect(x: -10, y: -9, width: 20, height: 18)), with: .color(.white))
            for j in [-5.0, 0, 5] {
                let stripe = Path { p in
                    p.move(to: CGPoint(x: j-1, y: -6))
                    p.addLine(to: CGPoint(x: j+1, y: 6))
                }
                g.stroke(stripe, with: .color(colors[i%3]), lineWidth: 3)
            }
        }
    }
}
