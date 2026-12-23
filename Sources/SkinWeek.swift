// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import Combine

/// Artwork coordinates are distances right and down from the titled window's
/// top left, including the title bar. Only the final frames use screen space.
struct SkinWeekLayout: Equatable {
    struct Target: Equatable {
        let icon: SkinPlacement
        let hit: CGRect
        let tucked: Bool
    }
    let targets: [Target]
    let lights: CGRect
    static let clearance = NSEdgeInsets(top: 55, left: 42, bottom: 80, right: 42)

    static func fitting(_ frame: CGRect, in usable: CGRect, minimum: CGSize) -> CGRect {
        let safe = CGRect(x: usable.minX + clearance.left, y: usable.minY + clearance.bottom,
                          width: usable.width - clearance.left - clearance.right,
                          height: usable.height - clearance.top - clearance.bottom)
        guard safe.width >= minimum.width, safe.height >= minimum.height else { return frame }
        let width = min(frame.width, safe.width), height = min(frame.height, safe.height)
        return CGRect(x: min(max(frame.minX, safe.minX), safe.maxX - width),
                      y: min(max(frame.minY, safe.minY), safe.maxY - height),
                      width: width, height: height)
    }

    private enum Edge { case top, left, right, bottom }
    private struct Motif {
        let id: String
        let edge: Edge
        let x, y, width, height, angle, slot: CGFloat

        init(_ id: String, _ edge: Edge, _ x: CGFloat, _ y: CGFloat,
             _ width: CGFloat, _ height: CGFloat, _ angle: CGFloat, _ slot: CGFloat) {
            self.id = id; self.edge = edge
            self.x = x; self.y = y; self.width = width; self.height = height
            self.angle = angle; self.slot = slot
        }

        func placed(at point: CGPoint, scale: CGFloat) -> SkinPlacement {
            let w = (width * scale).rounded(), h = (height * scale).rounded()
            let frame = CGRect(x: (point.x-w/2).rounded(), y: (point.y-h/2).rounded(), width: w, height: h)
            return SkinPlacement(id: id, frame: frame, angle: angle)
        }

        func small(height bar: CGFloat) -> SkinPlacement {
            let radians = abs(angle) * CGFloat.pi / 180
            let rotatedHeight = width * sin(radians) + height * cos(radians)
            return placed(at: CGPoint(x: slot, y: bar / 2), scale: max(16, bar - 5) / rotatedHeight)
        }
    }

    private static func motifs(_ w: CGFloat, _ h: CGFloat) -> [Motif] {
        // Each icon has its own title-bar slot so any subset can fold in.
        let bird = max(157, w * 0.15)
        let bell = w * 0.61
        return [
            Motif("robin", .top, bird, -19, 54, 56, -10, bird),
            Motif("bell", .top, bell, -16, 49, 46, 15, bell),
            Motif("stocking", .top, bell+56, -12, 47, 54, -17, bell+56),
            Motif("ginger", .right, w+13, h*0.295, 41, 45, -24, w*0.935),
            Motif("snowman", .left, -13, h*0.62, 43, 49, 17, w*0.388),
            Motif("tree", .bottom, 34, h+29, 62, 77, -9, w*0.244),
            Motif("gift", .bottom, 91, h+19, 50, 49, 12, w*0.244+47),
            Motif("mug", .bottom, w*0.442, h+17, 51, 53, -12, w*0.49),
            Motif("cat", .bottom, w*0.63, h+27, 112, 86, -3, w*0.802)
        ]
    }

    static func compact(width: CGFloat, height: CGFloat) -> [SkinPlacement] {
        motifs(width, height).map { $0.small(height: height) }
    }

    init(frame: CGRect, visible: CGRect, titleHeight: CGFloat) {
        let w = frame.width, h = frame.height
        let bar = max(22, titleHeight)
        let left = frame.minX - visible.minX, right = visible.maxX - frame.maxX
        let top = visible.maxY - frame.maxY, bottom = frame.minY - visible.minY
        // Keep missing space on one edge independent of the other three.
        let clearance = Self.clearance
        let available: [Edge: CGFloat] = [.left: left, .right: right, .top: top, .bottom: bottom]
        let ideal: [Edge: CGFloat] = [.left: clearance.left, .right: clearance.right,
                                      .top: clearance.top, .bottom: clearance.bottom]
        let offset: CGFloat = top < 14 ? 136 : 0
        lights = CGRect(x: offset, y: top < 14 ? -6 : -12, width: w-offset, height: 22)
        let usable = CGRect(x: -left, y: -top, width: visible.width, height: visible.height)
        targets = Self.motifs(w, h).map { motif in
            let scale = min(1, max(0, (available[motif.edge] ?? 0) / (ideal[motif.edge] ?? 1)))
            // Fold a sticker into the title bar if its outside area is clipped.
            let baseX = motif.edge == .left ? 0 : motif.edge == .right ? w : motif.x
            let baseY = motif.edge == .bottom ? h : motif.edge == .top ? 0 : motif.y
            let center = CGPoint(x: baseX + (motif.x-baseX)*scale, y: baseY + (motif.y-baseY)*scale)
            let normal = motif.placed(at: center, scale: scale)
            let tuck = scale < 0.66 || !usable.contains(normal.frame)
            let icon = tuck ? motif.small(height: bar) : normal
            // The entire painted layer ignores clicks. Each native button
            // covers just its own ornament, leaving the grid and frame free.
            var hit = icon.frame
            if tuck {
                hit = CGRect(x: floor(icon.frame.midX - max(28, hit.width)/2), y: 1,
                             width: max(28,hit.width), height: bar-2)
            } else {
                switch motif.edge {
                case .bottom: hit = hit.intersection(CGRect(x: 0, y: h, width: w, height: clearance.bottom))
                case .left: hit.size.width = -hit.minX
                case .right: hit = CGRect(x: w, y: hit.minY, width: hit.maxX-w, height: hit.height)
                case .top: break
                }
            }
            return Target(icon: icon, hit: hit, tucked: tuck)
        }
    }
}

/// A single passive canvas lets notes, confetti and the robin cross the
/// native frame. No global event monitors and no panel intercepting the grid.
private struct WeekArtwork: View {
    @ObservedObject var settings: SkinSettings
    let layout: SkinWeekLayout
    let offset: CGPoint
    @ObservedObject var effects: SkinEffects
    @ObservedObject var music: SkinMusic

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if settings.selectedPack?.layered == true {
                    Garland(pulse: effects.pulses["tree", default: 0])
                        .frame(width: layout.lights.width, height: layout.lights.height)
                        .offset(x: layout.lights.minX + offset.x, y: layout.lights.minY + offset.y)
                }
                ForEach(layout.targets.map(\.icon)) { place in
                    SkinSticker(pack: settings.selectedPack, id: place.id, pulse: effects.pulses[place.id, default: 0],
                                     playing: music.playing == place.id)
                        .frame(width: place.frame.width, height: place.frame.height)
                        .rotationEffect(.degrees(place.angle))
                        .position(x: offset.x + place.frame.midX, y: offset.y + place.frame.midY)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

private final class WeekDecorationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    init(frame: CGRect, id: String, passive: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        identifier = NSUserInterfaceItemIdentifier("skins." + id)
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        ignoresMouseEvents = passive
        // Completely clear pixels are skipped by WindowServer. Keep the
        // small button surfaces just hittable, including the piano keys.
        backgroundColor = passive ? .clear : NSColor.black.withAlphaComponent(0.005)
    }
}

private final class WeekDecorationButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { false }
}

@MainActor
final class SkinWeekWindows: NSObject {
    private weak var owner: NSWindow?
    private let settings: SkinSettings
    private var art: WeekDecorationPanel?
    private var controls: [String: WeekDecorationPanel] = [:]
    private var watcher: AnyCancellable?
    private var previous: SkinWeekLayout?
    private var suspended = false

    init(owner: NSWindow, settings: SkinSettings) {
        self.owner = owner
        self.settings = settings
        super.init()
        watcher = settings.$sound.map { _ in () }.merge(with: settings.music.objectWillChange)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.updateLabels() }
    }

    func remove() {
        let all = Array(controls.values) + [art].compactMap { $0 }
        for child in all {
            child.parent?.removeChildWindow(child)
            child.orderOut(nil)
            child.contentView = nil
            child.close()
        }
        controls.removeAll()
        art = nil
        previous = nil
    }

    func transition(_ inProgress: Bool, fullScreen: Bool) {
        suspended = inProgress
        settings.weekInFullScreen = fullScreen
        update()
    }

    func update() {
        guard let owner, settings.enabled, !suspended, !settings.weekInFullScreen,
              !owner.isMiniaturized, !owner.styleMask.contains(.fullScreen),
              let screen = owner.screen ?? NSScreen.main else { remove(); return }
        let f = owner.frame
        guard f.width >= 600, f.height > 100 else { remove(); return }
        let layout = SkinWeekLayout(frame: f, visible: screen.visibleFrame,
                                         titleHeight: f.height - owner.contentLayoutRect.height)
        let padding: CGFloat = 112
        let bounds = f.insetBy(dx: -padding, dy: -padding)
        let view = WeekArtwork(settings: settings, layout: layout, offset: CGPoint(x: padding,y: padding),
                               effects: settings.week, music: settings.music)
        if let art, let host = art.contentView as? NSHostingView<WeekArtwork> {
            if art.frame != bounds { art.setFrame(bounds, display: false) }
            // A pure move already carries all child panels along with it.
            if layout != previous { host.rootView = view }
        } else {
            let panel = WeekDecorationPanel(frame: bounds, id: "art", passive: true)
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            panel.contentView = host
            owner.addChildWindow(panel, ordered: .above)
            art = panel
        }
        for target in layout.targets {
            let id = target.icon.id, hit = target.hit
            let rect = CGRect(x: f.minX + hit.minX, y: f.maxY - hit.maxY,
                              width: hit.width, height: hit.height)
            if let existing = controls[id] {
                if existing.frame != rect { existing.setFrame(rect, display: false) }
            } else {
                let panel = WeekDecorationPanel(frame: rect, id: id, passive: false)
                let button = WeekDecorationButton(frame: CGRect(origin:.zero, size:rect.size))
                button.identifier = panel.identifier
                button.title = ""
                button.isBordered = false
                button.focusRingType = .none
                button.setButtonType(.momentaryChange)
                button.target = self
                button.action = #selector(press(_:))
                button.autoresizingMask = [.width,.height]
                panel.contentView = button
                owner.addChildWindow(panel, ordered: .above)
                controls[id] = panel
            }
        }
        let first = previous == nil
        previous = layout
        if first { updateLabels() }
    }

    func updateLabels() {
        guard let previous else { return }
        for target in previous.targets {
            let icon = target.icon
            let tune = settings.music.name(icon.id)
            let label = settings.sound ? settings.label(icon.id) + " · " + tune : settings.label(icon.id)
            let text = settings.music.playing == icon.id ? L("停止播放", "Stop playback") : label
            let button = controls[icon.id]?.contentView
            button?.toolTip = text
            button?.setAccessibilityLabel(text)
        }
    }

    @objc private func press(_ sender: NSButton) {
        guard let key = sender.identifier?.rawValue, key.hasPrefix("skins.") else { return }
        settings.week.press(String(key.dropFirst("skins.".count)), settings: settings)
    }
}
