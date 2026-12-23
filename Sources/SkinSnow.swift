// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import QuartzCore
import SwiftUI

struct SkinSnow: View {
    let intensity: Int
    let burst: Int
    let week: Bool
    var quiet: [CGRect] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if intensity > 0 {
            SnowSurface(heavy: intensity > 1, week: week, still: reduceMotion, burst: burst, quiet: quiet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct SnowSurface: NSViewRepresentable {
    let heavy: Bool
    let week: Bool
    let still: Bool
    let burst: Int
    let quiet: [CGRect]

    func makeNSView(context: Context) -> SnowView {
        let view = SnowView(frame: .zero)
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: SnowView, context: Context) {
        view.configure(self)
    }
}

/// The window server animates a pair of reusable sprites. Nothing on the
/// calendar or its hit targets needs to be redrawn as the snow moves.
private final class SnowView: NSView {
    private static let dot = sprite(crystal: false)
    private static let flake = sprite(crystal: true)
    private var options: SnowSurface?
    private var fall: CAEmitterLayer?
    private var puff: CAEmitterLayer?
    private let shade = CAShapeLayer()

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        clear()
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)
        visibilityChanged()
    }

    private func clear() {
        fall?.removeFromSuperlayer()
        puff?.removeFromSuperlayer()
        fall = nil
        puff = nil
    }

    @objc private func visibilityChanged() {
        if window?.occlusionState.contains(.visible) == true { needsLayout = true }
        else { clear() }
    }

    func configure(_ next: SnowSurface) {
        let previous = options
        options = next
        if previous?.quiet != next.quiet { needsLayout = true }
        if previous?.heavy != next.heavy || previous?.week != next.week || previous?.still != next.still {
            clear()
            needsLayout = true
        }
        if let previous, next.burst > 0, next.burst != previous.burst, !next.still, fall != nil {
            throwSnow()
        }
    }

    override func layout() {
        super.layout()
        guard let options, let layer, !bounds.isEmpty, window?.occlusionState.contains(.visible) == true else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if options.quiet.isEmpty {
            layer.mask = nil
        } else {
            let path = CGMutablePath()
            path.addRect(bounds)
            for box in options.quiet {
                let rect = CGRect(x: box.minX, y: bounds.height - box.maxY, width: box.width, height: box.height)
                if bounds.intersects(rect) { path.addRect(rect.intersection(bounds)) }
            }
            shade.frame = bounds
            shade.fillRule = .evenOdd
            shade.backgroundColor = CGColor(gray: 1, alpha: 0.16)
            shade.path = path
            if layer.mask !== shade { layer.mask = shade }
        }

        // Start one eighth of a window above its top. With a = v²/h the
        // flakes cross the visible height in h/v seconds. Use gravity for
        // the fall, independent of the line emitter's emission orientation.
        let speed: CGFloat = 27
        let duration = Float(1.7 * bounds.height / speed + 1)
        let field = fall ?? CAEmitterLayer()
        let changedHeight = field.bounds.height != bounds.height
        field.frame = bounds
        // NSView's unflipped coordinates start at the lower left.
        field.emitterPosition = CGPoint(x: bounds.width / 2, y: bounds.height * 1.125)
        field.emitterSize = CGSize(width: bounds.width + 38, height: 1)
        field.lifetime = duration
        let density: CGFloat = options.heavy ? 1150 : 2600
        let count = min(760, (bounds.width + 38) * bounds.height / density)
        field.birthRate = Float(count * speed / bounds.height)
        guard changedHeight || fall == nil else { return }
        field.emitterShape = .line
        field.emitterCells = [false, true].map { crystal in
            let cell = CAEmitterCell()
            cell.contents = crystal ? Self.flake : Self.dot
            cell.contentsScale = 4
            cell.birthRate = crystal ? 0.12 : 0.88
            cell.lifetime = 1
            cell.yAcceleration = -speed * speed / bounds.height
            cell.velocity = 2.4
            cell.emissionRange = 2 * .pi
            cell.scale = 0.85
            cell.scaleRange = 0.65
            cell.color = CGColor(gray: 1, alpha: options.week ? 0.47 : 0.32)
            cell.alphaRange = 0.34
            cell.spinRange = crystal ? 1.3 : 0
            return cell
        }
        guard fall == nil else {
            if options.still { field.timeOffset = TimeInterval(duration) }
            return
        }
        // Prime the complete height, including the stationary reduced-motion scene.
        if options.still {
            field.speed = 0
            field.timeOffset = TimeInterval(duration)
        } else {
            field.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - TimeInterval(duration)
            let breeze = CABasicAnimation(keyPath: "transform.translation.x")
            breeze.fromValue = -7
            breeze.toValue = 7
            breeze.duration = 3.5
            breeze.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breeze.autoreverses = true
            breeze.repeatCount = .infinity
            field.add(breeze, forKey: "breeze")
        }
        layer.addSublayer(field)
        fall = field
    }

    private func throwSnow() {
        guard let layer else { return }
        puff?.removeFromSuperlayer()
        let cloud = CAEmitterLayer()
        cloud.frame = bounds
        cloud.emitterPosition = CGPoint(x: 7, y: bounds.height * 0.34)
        cloud.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        let cell = CAEmitterCell()
        cell.contents = Self.dot
        cell.contentsScale = 3
        cell.birthRate = 180
        cell.duration = 0.14
        cell.lifetime = 1.5
        cell.velocity = 178
        cell.velocityRange = 128
        cell.emissionLongitude = 1
        cell.emissionRange = 0.93
        cell.yAcceleration = -273
        cell.scaleRange = 0.8
        cell.alphaSpeed = -0.67
        cloud.emitterCells = [cell]
        layer.addSublayer(cloud)
        puff = cloud
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) { [weak cloud] in cloud?.removeFromSuperlayer() }
    }

    private static func sprite(crystal: Bool) -> CGImage? {
        let size = crystal ? 40 : 16
        guard let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if crystal {
            c.translateBy(x: 20, y: 20)
            c.setStrokeColor(gray: 1, alpha: 1)
            c.setLineCap(.round)
            c.setLineWidth(3.4)
            for _ in 0..<6 {
                c.move(to: .zero)
                c.addLine(to: CGPoint(x: 0, y: 17))
                c.addLines(between: [CGPoint(x: -4.5, y: 13), CGPoint(x: 0, y: 9), CGPoint(x: 4.5, y: 13)])
                c.rotate(by: .pi / 3)
            }
            c.strokePath()
        } else {
            c.setFillColor(gray: 1, alpha: 1)
            c.fillEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14))
        }
        return c.makeImage()
    }
}
