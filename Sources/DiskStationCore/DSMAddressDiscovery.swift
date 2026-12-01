#if os(macOS)
import Foundation
import Network
import Security

public enum DSMAddressDiscovery {
    public static func isIPAddress(_ url: URL) -> Bool {
        url.host().flatMap(addressBytes) != nil
    }

    public static func verifiedURL(for address: URL) async -> URL? {
        guard (try? DSMClient.loginURL(for: address.absoluteString)) == address,
              let host = address.host(), let expectedPeer = addressBytes(host),
              var candidate = URLComponents(url: address, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let initial = await Probe.run(at: address, inspectCertificate: true)
        if initial.peer == expectedPeer { return address }

        for name in candidateHostnames(initial.names, address: host).prefix(4) {
            guard !Task.isCancelled else { return nil }
            candidate.host = name
            guard let url = candidate.url else { continue }
            let result = await Probe.run(at: url, inspectCertificate: false)
            if result.peer == expectedPeer { return url }
        }
        return nil
    }

    static func candidateHostnames(_ certificateNames: [String], address: String) -> [String] {
        let names = certificateNames.map { $0.lowercased() }
        let quickConnectSuffix = ".direct.quickconnect.to"
        let lanNames: [String] = IPv4Address(address).map { ip in
            let ipLabel = ip.rawValue.map(String.init).joined(separator: "-")
            return names.filter { $0.hasPrefix("*.") && $0.hasSuffix(quickConnectSuffix) }.map {
                ipLabel + String($0.dropFirst())
            }
        } ?? []

        var seen = Set<String>()
        return (lanNames + names).filter { name in
            guard name.utf8.count <= 253, name.contains("."), addressBytes(name) == nil else { return false }
            let labels = name.split(separator: ".", omittingEmptySubsequences: false)
            return labels.allSatisfy {
                $0.range(of: "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$", options: .regularExpression) != nil
            } && seen.insert(name).inserted
        }
    }

    private static func addressBytes(_ address: String) -> Data? {
        if let ipv4 = IPv4Address(address) { return ipv4.rawValue }
        if let ipv6 = IPv6Address(address) { return ipv6.rawValue }
        return nil
    }

    private final class Probe: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let inspectCertificate: Bool
        private let lock = NSLock()
        private var names: [String] = []
        private var peer: Data?

        private init(inspectCertificate: Bool) {
            self.inspectCertificate = inspectCertificate
        }

        static func run(at url: URL, inspectCertificate: Bool) async -> (names: [String], peer: Data?) {
            let probe = Probe(inspectCertificate: inspectCertificate)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 4
            configuration.timeoutIntervalForResource = 5
            configuration.waitsForConnectivity = true
            configuration.urlCache = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            let session = URLSession(configuration: configuration, delegate: probe, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }

            var request = URLRequest(url: url)
            request.httpMethod = "HEAD"
            let response = try? await session.data(for: request).1
            return probe.lock.withLock {
                // A certificate observed during a failed handshake is a hint only.
                (probe.names, response is HTTPURLResponse ? probe.peer : nil)
            }
        }

        func urlSession(
            _ session: URLSession,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            if inspectCertificate, let trust = challenge.protectionSpace.serverTrust,
               let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first {
                lock.withLock { names = Self.dnsNames(in: certificate) }
            }
            completionHandler(.performDefaultHandling, nil)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let url = task.originalRequest?.url,
                  let transaction = metrics.transactionMetrics.last, !transaction.isProxyConnection,
                  transaction.resourceFetchType == .networkLoad,
                  transaction.remotePort == (url.port ?? 443),
                  let address = transaction.remoteAddress else { return }
            lock.withLock { peer = DSMAddressDiscovery.addressBytes(address) }
        }

        private static func dnsNames(in certificate: SecCertificate) -> [String] {
            let key = kSecOIDSubjectAltName as String
            let valueKey = kSecPropertyKeyValue as String
            let labelKey = kSecPropertyKeyLabel as String
            guard let properties = SecCertificateCopyValues(certificate, [key] as CFArray, nil) as? [String: [String: Any]],
                  let entries = properties[key]?[valueKey] as? [[String: Any]] else { return [] }
            return entries.compactMap {
                guard $0[labelKey] as? String == "DNS Name" else { return nil }
                return $0[valueKey] as? String
            }
        }
    }
}
#endif
