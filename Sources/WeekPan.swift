// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// Share a single fractional displacement between the header, the time
/// lanes and today's marker. Rebuild the date layout only at day boundaries.
@MainActor
final class WeekPan: ObservableObject {
    final class Motion: ObservableObject {
        @Published var fraction: CGFloat = 0
    }
    let motion = Motion()
    @Published private(set) var shift: Int?
    private var position: CGFloat = 0
    private var settle: Task<Void, Never>?

    private func show(_ days: CGFloat) {
        position = days
        let nearest = Int(days.rounded())
        if shift != nearest { shift = nearest }
        motion.fraction = CGFloat(nearest) - days
    }

    func cancel() {
        settle?.cancel()
        settle = nil
        position = 0
        if motion.fraction != 0 { motion.fraction = 0 }
        if shift != nil { shift = nil }
    }

    func drag(_ days: CGFloat) {
        settle?.cancel()
        settle = nil
        show(days)
    }

    func scroll(_ delta: CGFloat, end: @escaping (Int) -> Void) {
        drag(position + delta)
        // Mice and some trackpads don't deliver a gesture-end phase.
        settle = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
            self?.finish(end)
        }
    }

    func finish(_ end: @escaping (Int) -> Void) {
        guard let shift else { return }
        settle?.cancel()
        let from = position
        let destination = shift == 0 && abs(from) >= 0.28 ? (from < 0 ? -1 : 1) : shift
        let delta = CGFloat(destination) - from
        let commit = { [weak self] in
            self?.cancel()
            if destination != 0 { end(destination) }
        }
        guard abs(delta) > 0.01, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            commit()
            return
        }
        settle = Task { [weak self] in
            for index in 1...6 {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let remaining = 1 - CGFloat(index) / 6
                self?.show(from + delta * (1 - remaining * remaining))
            }
            commit()
        }
    }
}

/// Only the day strip moves. The time gutter, scroll position, photo and
/// inspector remain in place. Stable slots keep the original mouse grab
/// alive even when the date under it has changed during a long drag.
struct WeekStrip<Content: View>: View {
    let days: [WeekDay]
    let count: Int
    let column: CGFloat
    @ObservedObject var motion: WeekPan.Motion
    @ViewBuilder let content: (WeekDay) -> Content

    var body: some View {
        let extra = days.count > count ? 1 : 0
        HStack(alignment: .top, spacing: 0) {
            if extra != 0 { content(days[0]).allowsHitTesting(false).accessibilityHidden(true) }
            ForEach(0..<count, id: \.self) { index in
                content(days[index + extra])
            }
            if extra != 0 { content(days[count+1]).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .fixedSize(horizontal: true, vertical: false)
        .offset(x: (motion.fraction - CGFloat(extra)) * column)
        .frame(width: CGFloat(count) * column, alignment: .leading)
        .clipped()
    }
}

/// A non-hit-testing sensor keeps normal vertical scrolling in AppKit.
/// The filter applies only over this window's date header and schedule.
struct WeekWheelInput: NSViewRepresentable {
    let pan: WeekPan
    let column: CGFloat
    let commit: (Int) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.detach() }

    final class Surface: NSView {
        var input: WeekWheelInput?
        private var monitor: Any?
        private var horizontal: Bool?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.consume(event) == true ? nil : event
            }
        }
        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            horizontal = nil
        }
        func consume(_ event: NSEvent) -> Bool {
            guard let input, input.column > 0, let window, window === event.window,
                  window.attachedSheet == nil, NSApp.modalWindow == nil,
                  NSEvent.pressedMouseButtons == 0,
                  event.modifierFlags.intersection([.control, .command, .option]).isEmpty,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            let shifted = event.modifierFlags.contains(.shift) && abs(dy) > abs(dx)
            let delta = shifted ? dy : dx
            let dominant = shifted || abs(dx) > abs(dy)
            // Snap at finger lift. Don't let the inertial tail skip more days.
            if !event.momentumPhase.isEmpty { return horizontal ?? dominant }
            if event.phase.contains(.began) || event.phase.isEmpty { horizontal = nil }
            if horizontal == nil && (dx != 0 || dy != 0) { horizontal = dominant }
            guard horizontal == true else { return false }
            if event.phase.contains(.cancelled) { input.pan.cancel(); return true }
            if delta != 0 {
                let movement = event.hasPreciseScrollingDeltas ? -delta / input.column : (delta < 0 ? 1.0 : -1.0)
                input.pan.scroll(movement, end: input.commit)
            }
            if event.phase.contains(.ended) { input.pan.finish(input.commit) }
            return true
        }
    }
}
