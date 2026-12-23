// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// The view under the pointer stays anchored throughout the drag. A separate
/// non-interactive layer paints the destination, even across day boundaries.
struct WeekDragInput: NSViewRepresentable {
    let item: DeadlineItem?
    let day: Date
    let start: Date
    let dayCount: Int
    let column: CGFloat
    let xOffset: CGFloat
    let hour: CGFloat
    let top: Bool
    let bottom: Bool
    let open: () -> Void
    let preview: (DeadlineItem?) -> Void
    let drop: (DeadlineItem, DeadlineItem) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) {
        let old = view.input
        view.input = self
        if old?.item != item || old?.column != column || old?.hour != hour || old?.day != day ||
            old?.start != start || old?.dayCount != dayCount ||
            old?.top != top || old?.bottom != bottom || old?.xOffset != xOffset {
            view.window?.invalidateCursorRects(for: view)
            view.abort(deferred: true)
        }
    }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.abort(deferred: true) }

    final class Surface: NSView {
        var input: WeekDragInput?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private var edge: CGFloat { min(6, floor(bounds.height / 4)) }

        private struct Grab {
            let input: WeekDragInput
            let point: CGPoint
            let kind: WeekDragKind
        }
        private var grab: Grab?
        private var dragged = false
        private var keyMonitor: Any?
        private var scrollTimer: Timer?
        private var lastLocation = CGPoint.zero
        private var proposed: DeadlineItem?

        override func resetCursorRects() {
            guard let input, input.item != nil else {
                addCursorRect(bounds, cursor: .pointingHand)
                return
            }
            let a = input.top ? edge : 0
            let b = input.bottom ? edge : 0
            addCursorRect(NSRect(x: 0, y: a, width: bounds.width, height: max(0, bounds.height - a - b)), cursor: .openHand)
            if a > 0 { addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: a), cursor: .resizeUpDown) }
            if b > 0 { addCursorRect(NSRect(x: 0, y: bounds.height-b, width: bounds.width, height: b), cursor: .resizeUpDown) }
        }

        override func mouseDown(with event: NSEvent) {
            abort()
            guard let input else { return }
            let point = convert(event.locationInWindow, from: nil)
            let kind: WeekDragKind
            if input.top && point.y < edge { kind = .start }
            else if input.bottom && point.y >= bounds.height - edge { kind = .end }
            else { kind = .move }
            grab = Grab(input: input, point: point, kind: kind)
        }

        private func startTracking() {
            dragged = true
            guard let item = grab?.input.item else { return }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.grab != nil else { return event }
                if event.keyCode == 53 { self.abort(); return nil }
                return event
            }
            NotificationCenter.default.addObserver(self, selector: #selector(resign),
                name: NSWindow.didResignKeyNotification, object: window)
            if item.allDay != true {
                let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scrollNearEdge() }
                }
                scrollTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }

        @objc private func resign() { abort() }

        private func endTracking() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            scrollTimer?.invalidate()
            scrollTimer = nil
            grab = nil
            dragged = false
            proposed = nil
        }

        func abort(deferred: Bool = false) {
            guard let grab else { return }
            let clear = proposed != nil
            endTracking()
            if clear {
                if deferred { DispatchQueue.main.async { grab.input.preview(nil) } }
                else { grab.input.preview(nil) }
            }
        }
        override func cancelOperation(_ sender: Any?) { abort() }

        private func scrollNearEdge() {
            guard let grab, let scroll = enclosingScrollView, let doc = scroll.documentView else { return }
            let clip = scroll.contentView
            let point = clip.convert(lastLocation, from: nil)
            guard clip.bounds.contains(point) else { return }
            let top = point.y - clip.bounds.minY, bottom = clip.bounds.maxY - point.y
            let step = min(7, (20 - min(top, bottom)) * 0.45)
            guard step > 0 else { return }
            let origin = clip.bounds.origin
            let y = max(0, min(doc.bounds.height - clip.bounds.height, origin.y + (top < bottom ? -step : step)))
            guard abs(origin.y - y) > 0.1 else { return }
            clip.scroll(to: CGPoint(x: origin.x, y: y))
            scroll.reflectScrolledClipView(clip)
            updatePreview(grab)
        }

        private func destination(_ grab: Grab) -> DeadlineItem? {
            let input = grab.input
            guard let original = input.item, input.column > 0, input.hour > 0 else { return nil }
            let point = convert(lastLocation, from: nil)
            let cal = FormDates.calendar
            let first = cal.startOfDay(for: input.start)
            let source = cal.startOfDay(for: input.day)
            let dx = Int(floor((input.xOffset + point.x) / input.column))
            guard let index = cal.dateComponents([.day], from: first, to: source).day,
                  (0..<WeekLayout.boundedDayCount(input.dayCount)).contains(index + dx) else { return nil }
            if original.allDay == true {
                guard (-22...(bounds.height + 22)).contains(point.y) else { return nil }
                return WeekDrag.adjusted(original, kind: .move, days: dx, steps: 0)
            }
            if let clip = enclosingScrollView?.contentView,
               !clip.bounds.contains(clip.convert(lastLocation, from: nil)) { return nil }
            let steps = Int(((point.y - grab.point.y) * 4 / input.hour).rounded())
            let days = grab.kind == .move ? dx : 0
            guard let result = WeekDrag.adjusted(original, kind: grab.kind, days: days, steps: steps) else { return nil }
            // Do not silently wrap a drop beyond the top or bottom of a day.
            if grab.kind == .move, cal.isDate(original.due, inSameDayAs: input.day),
               let target = cal.date(byAdding: .day, value: dx, to: input.day),
               !cal.isDate(result.due, inSameDayAs: target) { return nil }
            return result
        }

        private func updatePreview(_ grab: Grab) {
            let next = destination(grab)
            if proposed != next {
                proposed = next
                grab.input.preview(next)
            }
            (grab.kind == .move ? NSCursor.closedHand : NSCursor.resizeUpDown).set()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let grab else { return }
            lastLocation = event.locationInWindow
            let p = convert(lastLocation, from: nil)
            if !dragged {
                guard hypot(p.x - grab.point.x, p.y - grab.point.y) >= 4 else { return }
                startTracking()
            }
            if grab.input.item != nil { updatePreview(grab) }
        }

        override func mouseUp(with event: NSEvent) {
            guard let grab else { return }
            lastLocation = event.locationInWindow
            let point = convert(lastLocation, from: nil)
            let click = !dragged && hypot(point.x - grab.point.x, point.y - grab.point.y) < 4
            let final = dragged ? destination(grab) : nil
            abort()
            if click { grab.input.open() }
            else if let item = grab.input.item, let final { grab.input.drop(item, final) }
        }
    }
}
