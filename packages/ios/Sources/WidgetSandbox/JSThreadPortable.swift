import Foundation

#if !canImport(Darwin)
/// The same thread without a CFRunLoop: a queue of blocks and timers behind one condition.
public final class JSThread {
    public static let stackSize = 8 << 20
    public static let jsStackLimit = 6 << 20

    private final class State {
        let condition = NSCondition()
        var blocks: [() -> Void] = []
        var timers: [(fires: DispatchTime, order: Int, handle: Scheduled, action: () -> Void)] = []
        var scheduled = 0
        var stopped = false
        var operationWatchdog: (() -> (() -> Void))?

        func enter() {
            while let next = take() { next() }
        }

        private func take() -> (() -> Void)? {
            condition.lock()
            defer { condition.unlock() }
            while true {
                if !blocks.isEmpty { return blocks.removeFirst() }
                if stopped { return nil }
                timers.removeAll { $0.handle.isCancelled }
                guard let first = timers.indices.min(by: { (timers[$0].fires, timers[$0].order) < (timers[$1].fires, timers[$1].order) }) else {
                    condition.wait()
                    continue
                }
                let now = DispatchTime.now(), fires = timers[first].fires
                if fires <= now {
                    let timer = timers.remove(at: first)
                    return { if !timer.handle.isCancelled { timer.action() } }
                }
                let left = Double(fires.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000
                _ = condition.wait(until: Date(timeIntervalSinceNow: left))
            }
        }

        func guarded(_ block: @escaping () -> Void) -> () -> Void {
            guard let watchdog = operationWatchdog else { return block }
            return {
                let finish = watchdog()
                defer { finish() }
                block()
            }
        }
    }

    private let thread: Thread
    private let state = State()

    public init(name: String, qos: QualityOfService = .userInitiated) {
        let state = self.state
        thread = Thread { state.enter() }
        thread.name = name
        thread.stackSize = Self.stackSize
        thread.qualityOfService = qos
        thread.start()
    }

    public var operationWatchdog: (() -> (() -> Void))? {
        get {
            state.condition.lock()
            defer { state.condition.unlock() }
            return state.operationWatchdog
        }
        set {
            state.condition.lock()
            state.operationWatchdog = newValue
            state.condition.unlock()
        }
    }

    public var isCurrent: Bool { Thread.current === thread }

    /// Runs `block` on the thread, after everything queued before it.
    public func async(_ block: @escaping () -> Void) {
        state.condition.lock()
        defer { state.condition.unlock() }
        guard !state.stopped else { return }
        state.blocks.append(state.guarded(block))
        state.condition.signal()
    }

    /// Runs `block` on the thread and waits for it (inline when already there).
    public func sync<T>(_ block: @escaping () -> T) -> T {
        if isCurrent { return block() }
        let done = DispatchSemaphore(value: 0)
        var result: T?
        async { result = block(); done.signal() }
        done.wait()
        return result!
    }

    public final class Scheduled {
        private let lock = NSLock()
        private var cancelled = false

        fileprivate var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        /// Safe from any thread; the block will not run after this returns.
        public func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    /// Runs `block` on the thread after `delay` seconds unless cancelled.
    public func after(_ delay: TimeInterval, _ block: @escaping () -> Void) -> Scheduled {
        let handle = Scheduled()
        state.condition.lock()
        defer { state.condition.unlock() }
        guard !state.stopped else { return handle }
        state.scheduled += 1
        state.timers.append((.now() + max(0, delay), state.scheduled, handle, state.guarded(block)))
        state.condition.signal()
        return handle
    }

    /// Ends the thread once queued work has run.
    public func stop() {
        state.condition.lock()
        state.stopped = true
        state.condition.signal()
        state.condition.unlock()
    }
}
#endif
