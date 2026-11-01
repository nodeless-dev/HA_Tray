import Foundation
import Network

public final class NetworkPathObserver: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.hatray.network-path", qos: .utility)
    private let lock = NSLock()
    private var continuation: AsyncStream<Bool>.Continuation?
    private var started = false

    public init() {}

    deinit {
        monitor.pathUpdateHandler = nil
        monitor.cancel()
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
    }

    public func updates() -> AsyncStream<Bool> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            lock.withLock {
                self.continuation = continuation
                if !started {
                    started = true
                    monitor.pathUpdateHandler = { [weak self] path in
                        guard let self else { return }
                        _ = self.lock.withLock {
                            self.continuation?.yield(path.status == .satisfied)
                        }
                    }
                    monitor.start(queue: queue)
                }
            }

            continuation.onTermination = { [weak self] _ in
                self?.stop()
            }
        }
    }

    public func stop() {
        lock.withLock {
            continuation = nil
            if started {
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                started = false
            }
        }
    }
}
