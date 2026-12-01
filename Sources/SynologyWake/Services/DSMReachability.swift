import Foundation
import Network

enum DSMReachability {
    private static let queue = DispatchQueue(label: "com.mylokaye.SynologyWake.reachability")

    @MainActor
    static func monitor(at url: URL, onUpdate: (Bool) -> Void) async {
        let clock = ContinuousClock()
        while !Task.isCancelled {
            let nextCheck = clock.now + .seconds(15)
            let reachable = await isOnline(at: url)
            guard !Task.isCancelled else { return }
            onUpdate(reachable)
            try? await clock.sleep(until: nextCheck)
        }
    }

    private static func isOnline(at url: URL) async -> Bool {
        guard let host = url.host(),
              let portNumber = UInt16(exactly: url.port ?? 443),
              let port = NWEndpoint.Port(rawValue: portNumber) else {
            return false
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)

        // A TCP handshake confirms the DSM port is reachable without signing in or sending data.
        return await withCheckedContinuation { continuation in
            let timeout = DispatchWorkItem { connection.cancel() }
            connection.stateUpdateHandler = { state in
                let isOnline: Bool
                switch state {
                case .ready:
                    isOnline = true
                case .failed, .cancelled:
                    isOnline = false
                default:
                    return
                }
                connection.stateUpdateHandler = nil
                timeout.cancel()
                connection.cancel()
                continuation.resume(returning: isOnline)
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + .seconds(3), execute: timeout)
        }
    }
}
