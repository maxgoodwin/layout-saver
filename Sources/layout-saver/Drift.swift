import AppKit

/// Four values, one per window edge.
struct DriftEdges: Equatable {
    var left: CGFloat = 0
    var right: CGFloat = 0
    var top: CGFloat = 0
    var bottom: CGFloat = 0
}

/// One step of moving a window to a new frame.
enum FrameStep: Equatable {
    case size(CGSize)
    case position(CGPoint)
}

/// Where drift last left a window, so a later tick can tell whether something
/// else (the user, Apply, Undo) has moved it since.
struct DriftEntry: Equatable {
    var baseOrigin: CGPoint
    var baseSize: CGSize
    /// How far each edge is from the base frame, positive meaning right or down.
    var offsets: DriftEdges
    /// The sign of the next step of each edge, -1 or 1.
    var directions: DriftEdges
    /// The origin and size the window actually has after the last tick.
    var lastOrigin: CGPoint
    var lastSize: CGSize
}

/// Pure drift maths, free of AppKit/AX so it can be unit tested.
struct DriftPlanner {
    var stepSize: CGFloat = 4
    var maxOffset: CGFloat = 20
    var minLength: CGFloat = 200
    /// Returns -1 or 1; injectable for tests.
    var randomDirection: () -> Int = { Bool.random() ? 1 : -1 }

    /// AX rounds positions, so allow a small difference before treating a window as moved.
    private let moveTolerance: CGFloat = 1.5

    private func nextDirection() -> CGFloat {
        randomDirection() < 0 ? -1 : 1
    }

    /// Keeps a window inside [lower, upper]. A window longer than the range is left alone.
    private func clampOrigin(_ origin: CGFloat, length: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard length <= upper - lower else { return origin }
        return min(max(origin, lower), upper - length)
    }

    private func makeEntry(origin: CGPoint, size: CGSize, bounds: CGRect) -> DriftEntry {
        let base = CGPoint(
            x: clampOrigin(origin.x, length: size.width, lower: bounds.minX, upper: bounds.maxX),
            y: clampOrigin(origin.y, length: size.height, lower: bounds.minY, upper: bounds.maxY)
        )
        return DriftEntry(
            baseOrigin: base, baseSize: size,
            offsets: DriftEdges(),
            directions: DriftEdges(left: nextDirection(), right: nextDirection(), top: nextDirection(), bottom: nextDirection()),
            lastOrigin: base, lastSize: size
        )
    }

    func wasMovedExternally(_ entry: DriftEntry, position: CGPoint, size: CGSize) -> Bool {
        abs(position.x - entry.lastOrigin.x) > moveTolerance
            || abs(position.y - entry.lastOrigin.y) > moveTolerance
            || abs(size.width - entry.lastSize.width) > moveTolerance
            || abs(size.height - entry.lastSize.height) > moveTolerance
    }

    /// One step of a reflecting walk: reverses at the ends of the range and always moves
    /// unless the range is a single point.
    private func walk(_ offset: CGFloat, _ direction: CGFloat, low: CGFloat, high: CGFloat) -> (offset: CGFloat, direction: CGFloat) {
        var heading = direction
        var next = offset + heading * stepSize
        if next > high || next < low {
            heading = -heading
            next = offset + heading * stepSize
        }
        return (min(max(next, low), high), heading)
    }

    /// The range of the two edges of one axis, measured from the base frame. Each edge may use
    /// at most half of the length above `minLength`, so both together keep the minimum.
    private func edgeRanges(base: CGFloat, length: CGFloat, lower: CGFloat, upper: CGFloat) -> (near: (low: CGFloat, high: CGFloat), far: (low: CGFloat, high: CGFloat)) {
        let inward = min(maxOffset, max(0, (length - minLength) / 2))
        return (
            near: (min(0, max(-maxOffset, lower - base)), inward),
            far: (-inward, max(0, min(maxOffset, upper - (base + length))))
        )
    }

    /// Computes the next entry for a window; `lastOrigin` and `lastSize` are the frame to request.
    func advance(_ entry: DriftEntry?, position: CGPoint, size: CGSize, bounds: CGRect, canResize: Bool = true) -> DriftEntry {
        var state = entry ?? makeEntry(origin: position, size: size, bounds: bounds)
        if wasMovedExternally(state, position: position, size: size) {
            state = makeEntry(origin: position, size: size, bounds: bounds)
        }

        let base = state.baseOrigin
        let baseSize = state.baseSize
        var offsets = state.offsets
        var directions = state.directions

        if canResize {
            let x = edgeRanges(base: base.x, length: baseSize.width, lower: bounds.minX, upper: bounds.maxX)
            let y = edgeRanges(base: base.y, length: baseSize.height, lower: bounds.minY, upper: bounds.maxY)
            (offsets.left, directions.left) = walk(offsets.left, directions.left, low: x.near.low, high: x.near.high)
            (offsets.right, directions.right) = walk(offsets.right, directions.right, low: x.far.low, high: x.far.high)
            (offsets.top, directions.top) = walk(offsets.top, directions.top, low: y.near.low, high: y.near.high)
            (offsets.bottom, directions.bottom) = walk(offsets.bottom, directions.bottom, low: y.far.low, high: y.far.high)
        } else {
            // Both edges of an axis move together so the size never changes.
            func translate(_ offset: CGFloat, _ direction: CGFloat, base: CGFloat, length: CGFloat, lower: CGFloat, upper: CGFloat) -> (offset: CGFloat, direction: CGFloat) {
                walk(offset, direction,
                     low: min(0, max(-maxOffset, lower - base)),
                     high: max(0, min(maxOffset, upper - length - base)))
            }
            (offsets.left, directions.left) = translate(offsets.left, directions.left, base: base.x, length: baseSize.width, lower: bounds.minX, upper: bounds.maxX)
            (offsets.top, directions.top) = translate(offsets.top, directions.top, base: base.y, length: baseSize.height, lower: bounds.minY, upper: bounds.maxY)
            offsets.right = offsets.left
            offsets.bottom = offsets.top
            directions.right = directions.left
            directions.bottom = directions.top
        }

        let length = CGSize(width: baseSize.width - offsets.left + offsets.right, height: baseSize.height - offsets.top + offsets.bottom)
        state.offsets = offsets
        state.directions = directions
        state.lastOrigin = CGPoint(
            x: clampOrigin(base.x + offsets.left, length: length.width, lower: bounds.minX, upper: bounds.maxX),
            y: clampOrigin(base.y + offsets.top, length: length.height, lower: bounds.minY, upper: bounds.maxY)
        )
        state.lastSize = length
        return state
    }

    /// True when a height change on a window that is, or becomes, close to full display
    /// height needs the intermediate shrink first.
    static func needsLeaveStep(currentHeight: CGFloat, requestedHeight: CGFloat, displayHeight: CGFloat, margin: CGFloat = 28) -> Bool {
        guard currentHeight != requestedHeight else { return false }
        return currentHeight >= displayHeight - margin || requestedHeight >= displayHeight - margin
    }

    /// The ordered steps that take a window from `current` to `target`. A window cannot grow
    /// past the bottom of the display, so it shrinks first, moves, then grows, which keeps
    /// every intermediate frame on screen. The leave step exists because macOS ignores small
    /// height cuts on a window that fills the display height.
    static func frameSteps(current: CGRect, target: CGRect, displayHeight: CGFloat, minLength: CGFloat = 200) -> [FrameStep] {
        var steps: [FrameStep] = []
        var size = current.size

        if needsLeaveStep(currentHeight: size.height, requestedHeight: target.height, displayHeight: displayHeight) {
            size.height = max(minLength, min(size.height, target.height) - 40)
            steps.append(.size(size))
        }

        let smaller = CGSize(width: min(size.width, target.width), height: min(size.height, target.height))
        if smaller != size {
            size = smaller
            steps.append(.size(size))
        }
        if target.origin != current.origin {
            steps.append(.position(target.origin))
        }
        if target.size != size {
            steps.append(.size(target.size))
        }
        return steps
    }

    /// Replaces the requested frame with the real one once the window has answered the
    /// size request, so the entry reflects reality even if an app refused the resize.
    /// The result never leaves the display.
    func settle(_ planned: DriftEntry, actualSize: CGSize, bounds: CGRect) -> DriftEntry {
        let origin = CGPoint(
            x: clampOrigin(planned.lastOrigin.x, length: actualSize.width, lower: bounds.minX, upper: bounds.maxX),
            y: clampOrigin(planned.lastOrigin.y, length: actualSize.height, lower: bounds.minY, upper: bounds.maxY)
        )
        var result = planned
        result.lastOrigin = origin
        result.lastSize = actualSize
        result.offsets = DriftEdges(
            left: origin.x - planned.baseOrigin.x,
            right: (origin.x + actualSize.width) - (planned.baseOrigin.x + planned.baseSize.width),
            top: origin.y - planned.baseOrigin.y,
            bottom: (origin.y + actualSize.height) - (planned.baseOrigin.y + planned.baseSize.height)
        )
        return result
    }
}

@MainActor
final class DriftController {
    private var timer: Timer?
    private var entries: [String: DriftEntry] = [:]
    private var isTicking = false
    private var generation = 0
    private let planner = DriftPlanner()

    func start() {
        stop()
        let interval = TimeInterval(Preferences.driftIntervalMinutes * 60)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        entries.removeAll()
        generation += 1
    }

    private func tick() async {
        guard !isTicking, AccessibilityPermission.isTrusted else { return }
        guard let chosenDisplay = Preferences.driftDisplayUUID else { return }

        isTicking = true
        defer { isTicking = false }
        let startedIn = generation

        var updated: [String: DriftEntry] = [:]

        for window in WindowManager.driftWindows() {
            let center = CGPoint(x: window.position.x + window.size.width / 2, y: window.position.y + window.size.height / 2)
            guard let display = DisplayFingerprint.display(containing: center), display.uuid == chosenDisplay else { continue }

            let planned = planner.advance(entries[window.key], position: window.position, size: window.size, bounds: display.bounds, canResize: window.canResize)
            let entry = await apply(planned, to: window, bounds: display.bounds)
            updated[window.key] = entry
        }

        if generation == startedIn { entries = updated }
    }

    private func apply(_ planned: DriftEntry, to window: WindowManager.DriftWindow, bounds: CGRect) async -> DriftEntry {
        let current = CGRect(origin: window.position, size: window.size)
        let target = CGRect(origin: planned.lastOrigin, size: planned.lastSize)
        var size = window.size
        for step in DriftPlanner.frameSteps(current: current, target: target, displayHeight: bounds.height, minLength: planner.minLength) {
            switch step {
            case .position(let origin):
                WindowManager.setPosition(origin, on: window.element)
            case .size(let requested):
                WindowManager.setSize(requested, on: window.element)
                size = await settledSize(of: window.element, requested: requested, initial: size)
            }
        }

        let actualSize = WindowManager.frame(of: window.element)?.size ?? size
        let entry = planner.settle(planned, actualSize: actualSize, bounds: bounds)
        let currentOrigin = WindowManager.frame(of: window.element)?.origin ?? window.position
        if entry.lastOrigin != currentOrigin {
            WindowManager.setPosition(entry.lastOrigin, on: window.element)
        }
        return entry
    }

    /// Polls until the window reaches the requested size or stops changing, for up to 400 ms.
    private func settledSize(of element: AXUIElement, requested: CGSize, initial: CGSize) async -> CGSize {
        var previous = initial
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard let current = WindowManager.frame(of: element)?.size else { return previous }
            if current == requested || current == previous { return current }
            previous = current
        }
        return previous
    }
}
