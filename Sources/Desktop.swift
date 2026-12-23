// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

private final class DesktopPanel: NSPanel {
    var makeMenu: (() -> NSMenu?)?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        // Handle the secondary click before a SwiftUI row, sticker or drag handle sees it.
        let secondary = event.type == .rightMouseDown ||
            (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        if secondary, let view = contentView, let menu = makeMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return
        }
        super.sendEvent(event)
    }
}

/// The desktop window is transparent outside the glass. WindowServer can
/// skip that area before the hosted SwiftUI buttons ever see a mouse event.
/// Give just the six stationary button bounds a tiny amount of backing ink.
private final class DesktopBacking: NSView {
    private var targets: [CGRect] = []

    func updateTargets(size: CGSize, enabled: Bool) {
        let next = enabled ? SkinPlacement.layout(in: size, surface: .note).map { icon in
            // The artwork uses top-left coordinates. AppKit draws from below.
            CGRect(x: icon.frame.minX, y: size.height - icon.frame.maxY,
                   width: icon.frame.width, height: icon.frame.height)
        } : []
        guard next != targets else { return }
        targets = next
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.black.withAlphaComponent(0.01).setFill()
        for target in targets where target.intersects(dirtyRect) { target.fill() }
    }
}

private struct DesktopNote: View {
    let timeline: Timeline
    let skins: SkinSettings
    var body: some View {
        timeline.modifier(SkinFrame(settings: skins, surface: .note))
    }
}
private final class WidgetHost: NSHostingView<DesktopNote> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Desktop {
    private let defaults: UserDefaults
    private let panel: DesktopPanel
    private let container = DesktopBacking()
    private let glass = NSVisualEffectView()
    private let skins: SkinSettings
    private var host: WidgetHost?
    private var dragging = false
    private var screenForDrag: NSScreen?
    var pinned: Bool {
        get { defaults.bool(forKey: "pinned") }
        set { defaults.set(newValue, forKey: "pinned"); updateLevel() }
    }
    var visible: Bool { panel.isVisible }
    var window: NSWindow { panel }
    private var frameName: String { expanded ? "widePosition" : "smallPosition" }
    private(set) var expanded = false
    var unlocked = false

    init(defaults: UserDefaults, skins: SkinSettings, makeMenu: (() -> NSMenu?)? = nil) {
        self.defaults = defaults
        self.skins = skins
        panel = DesktopPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.makeMenu = makeMenu
        panel.title = L("知更 · Robin", "Robin")
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isExcludedFromWindowsMenu = true
        panel.isRestorable = false
        panel.animationBehavior = .none
        panel.tabbingMode = .disallowed
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.material = .underWindowBackground
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        // Only the note itself has glass. Its ornaments can overhang the
        // rounded edges without taking space away from any agenda row.
        container.addSubview(glass)
        panel.contentView = container
        updateLevel()
    }

    private func updateLevel() {
        panel.level = pinned ? .floating : .init(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, pinned ? .fullScreenAuxiliary : .fullScreenNone]
    }
    private func constrain(_ point: CGPoint, _ size: CGSize, to screen: NSScreen) -> CGPoint {
        let f = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        return CGPoint(x: min(max(point.x, f.minX), f.maxX-size.width).rounded(),
                       y: min(max(point.y, f.minY), f.maxY-size.height).rounded())
    }
    private func identifier(_ screen: NSScreen) -> Int {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? -1
    }
    private func placement(on screen: NSScreen, size: CGSize, position: [String:Double]?) -> CGPoint {
        let f = screen.visibleFrame
        var origin = expanded ? CGPoint(x: f.midX - size.width/2, y: f.minY + 17)
                              : CGPoint(x: f.maxX - size.width - 23, y: f.maxY - size.height - 24)
        if let position, let x = position["x"], let y = position["y"] {
            origin.x = f.minX + x*f.width - (expanded ? size.width/2 : size.width)
            origin.y = f.minY + y*f.height - (expanded ? 0 : size.height)
        }
        return constrain(origin, size, to: screen)
    }

    func show(_ agenda: Agenda, action: @escaping (MemoAction) -> Void) {
        guard !dragging else { return }
        let title = L("知更 · Robin", "Robin")
        if panel.title != title { panel.title = title }
        let changedShape = expanded != agenda.expanded
        expanded = agenda.expanded
        if changedShape { unlocked = false }
        let position = defaults.dictionary(forKey: frameName) as? [String:Double]
        let preferred = NSScreen.screens.first { Double(identifier($0)) == position?["display"] }
        guard let screen = preferred ?? NSScreen.screens.first else { return }
        let trim = skins.enabled ? SkinSurface.note.trim : EdgeInsets()
        let extra = trim.top + trim.bottom
        let available = screen.visibleFrame.size
        let noteSize = agenda.size(available: CGSize(width: available.width, height: available.height - extra))
        let size = CGSize(width: noteSize.width, height: noteSize.height + extra)
        let frame = CGRect(origin: placement(on: screen, size: size, position: preferred == nil ? nil : position), size: size)
        let content = DesktopNote(timeline: Timeline(agenda: agenda, unlocked: unlocked, size: noteSize, act: action),
                                  skins: skins)
        if changedShape { host?.removeFromSuperview(); host = nil }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        container.updateTargets(size: size, enabled: skins.enabled)
        glass.frame = CGRect(origin: CGPoint(x: 0, y: trim.bottom), size: noteSize)
        if let host { host.rootView = content }
        else {
            let h = WidgetHost(rootView: content)
            h.sizingOptions = []
            h.frame = CGRect(origin: .zero, size: size)
            h.autoresizingMask = [.width, .height]
            panel.contentView?.addSubview(h)
            host = h
        }
        host?.frame = NSRect(origin: .zero, size: size)
        if !panel.isVisible { panel.orderFrontRegardless() }
        panel.invalidateShadow()
    }

    func move(_ point: CGPoint) {
        guard unlocked, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? panel.screen else { return }
        dragging = true
        screenForDrag = screen
        panel.setFrameOrigin(constrain(point, panel.frame.size, to: screen))
    }
    func endMove() {
        defer { dragging = false; screenForDrag = nil; unlocked = false }
        guard dragging, let screen = screenForDrag ?? panel.screen else { return }
        let f = screen.visibleFrame, rect = panel.frame
        let x = ((expanded ? rect.midX : rect.maxX)-f.minX)/f.width
        let y = ((expanded ? rect.minY : rect.maxY)-f.minY)/f.height
        defaults.set(["x": Double(x), "y": Double(y), "display": Double(identifier(screen))], forKey: frameName)
    }
    func resetPositions() {
        endMove()
        defaults.removeObject(forKey: "smallPosition")
        defaults.removeObject(forKey: "widePosition")
    }
    func hide() {
        endMove()
        skins.note.stop(skins.music)
        panel.orderOut(nil)
    }
}
