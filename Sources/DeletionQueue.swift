// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Combine

struct PendingDeletion: Identifiable {
    let id = UUID()
    let item: DeadlineItem
    let deadline: ContinuousClock.Instant

    var remainingSeconds: Int {
        let left = ContinuousClock.now.duration(to: deadline).components
        return max(0, Int(left.seconds) + (left.attoseconds > 0 ? 1 : 0))
    }
}

/// Until a deadline passes the original event stays in both stores. Only
/// presentation changes, so undo never creates a new meeting or stale link.
@MainActor
final class DeletionQueue: ObservableObject {
    @Published private(set) var pending: [PendingDeletion] = []
    private var ready: [PendingDeletion] = []
    private var timer: Task<Void, Never>?
    private var submitting = false
    var delay: Duration = .seconds(10)
    var didChange: (() -> Void)?
    var commit: ((DeadlineItem, @escaping () -> Void) -> Void)?

    var isEmpty: Bool { pending.isEmpty && ready.isEmpty }
    var hidden: [DeadlineItem] { (pending + ready).map(\.item) }

    func contains(_ item: DeadlineItem) -> Bool {
        guard !isEmpty else { return false }
        return hidden.contains { saved in
            if saved.id == item.id { return true }
            guard let a = saved.calendarLink, let b = item.calendarLink else { return false }
            return a.matches(b)
        }
    }

    func enqueue(_ item: DeadlineItem) {
        guard !contains(item) else { return }
        pending.append(PendingDeletion(item: item, deadline: .now.advanced(by: delay)))
        schedule()
        didChange?()
    }

    @discardableResult
    func undoLatest() -> Bool {
        // A menu or a busy main thread can delay the wakeup. Check the clock
        // here too, so a late key press cannot race a committed deletion.
        guard let latest = pending.last, latest.deadline > .now else { return false }
        pending.removeLast()
        schedule()
        didChange?()
        return true
    }

    private func schedule() {
        timer?.cancel()
        guard let next = pending.map(\.deadline).min() else { timer = nil; return }
        timer = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }

    private func expire() {
        let now = ContinuousClock.now
        ready.append(contentsOf: pending.filter { $0.deadline <= now })
        pending.removeAll { $0.deadline <= now }
        schedule()
        submitNext()
    }

    private func submitNext() {
        guard !submitting, let next = ready.first, let commit else { return }
        submitting = true
        // Keep the event hidden through all read callbacks from EventKit.
        commit(next.item) { [weak self] in
            guard let self, ready.first?.id == next.id else { return }
            ready.removeFirst()
            submitting = false
            didChange?()
            submitNext()
        }
    }

    deinit { timer?.cancel() }
}
