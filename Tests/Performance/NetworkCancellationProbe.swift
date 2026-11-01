import Dispatch
import Foundation
import Network

private final class Greeting: @unchecked Sendable {
    private let lock = NSLock()
    private var received = false

    func record(data: Data?, error: NWError?) {
        lock.withLock { received = data != nil && error == nil }
    }

    var isValid: Bool { lock.withLock { received } }
}

@main
struct NetworkCancellationProbe {
    static func main() {
        guard CommandLine.arguments.count == 3,
              let port = UInt16(CommandLine.arguments[1]),
              let count = Int(CommandLine.arguments[2]), count > 0,
              let url = URL(string: "ws://127.0.0.1:\(port)/api/websocket") else {
            fputs("Usage: NetworkCancellationProbe <port> <count>\n", stderr)
            exit(2)
        }
        let queue = DispatchQueue(label: "ha-tray-cancellation-probe")
        let clock = ContinuousClock()
        let began = clock.now
        for index in 0..<count {
            let options = NWProtocolWebSocket.Options()
            let parameters = NWParameters.tcp
            parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
            let connection = NWConnection(to: .url(url), using: parameters)
            let ready = DispatchSemaphore(value: 0)
            connection.stateUpdateHandler = { state in
                if case .ready = state { ready.signal() }
            }
            connection.start(queue: queue)
            guard ready.wait(timeout: .now() + 5) == .success else {
                connection.cancel()
                fputs("Connection \(index + 1) did not become ready.\n", stderr)
                exit(1)
            }
            let first = DispatchSemaphore(value: 0)
            let greeting = Greeting()
            connection.receiveMessage { data, _, _, error in
                greeting.record(data: data, error: error)
                first.signal()
            }
            guard first.wait(timeout: .now() + 5) == .success, greeting.isValid else {
                connection.cancel()
                fputs("Connection \(index + 1) did not receive the greeting.\n", stderr)
                exit(1)
            }
            let completed = DispatchSemaphore(value: 0)
            connection.receiveMessage { _, _, _, _ in completed.signal() }
            connection.cancel()
            guard completed.wait(timeout: .now() + 2) == .success else {
                fputs("Cancellation did not finish the pending read on connection \(index + 1).\n", stderr)
                exit(1)
            }
        }
        print("PASS: \(count) pending reads finished after cancellation in \(began.duration(to: clock.now)).")
    }
}
