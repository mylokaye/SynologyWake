import DiskStationCore
import Foundation
import Observation

@MainActor
@Observable
final class DiskStationConnection {
    private let client = DSMClient()
    private var session: DSMClient.Session?

    var password = ""
    var code = ""
    private(set) var isBusy = false
    private(set) var accountError: String?
    private(set) var wakeError: String?
    private(set) var wakeStatus: String?

    var isSignedIn: Bool { session != nil }

    func signIn(server: String, account: String) async {
        guard !isBusy, session == nil else { return }
        accountError = nil
        isBusy = true
        defer {
            code = ""
            isBusy = false
        }

        do {
            session = try await client.signIn(
                server: server,
                account: account.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                code: code.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            password = ""
        } catch {
            accountError = Self.message(for: error)
        }
    }

    func signOut() async {
        guard !isBusy, let session else { return }
        accountError = nil
        isBusy = true
        defer {
            self.session = nil
            isBusy = false
        }

        do {
            try await client.signOut(session)
        } catch {
            accountError = "Local session cleared. DSM sign-out failed. \(Self.message(for: error))"
        }
    }

    func wake(macAddress: String, broadcastAddress: String) {
        wakeError = nil
        wakeStatus = nil
        do {
            try WakeOnLAN.send(macAddress: macAddress, broadcastAddress: broadcastAddress)
            wakeStatus = "Wake packet sent at \(Date.now.formatted(date: .omitted, time: .standard))."
        } catch {
            wakeError = error.localizedDescription
        }
    }

    private static func message(for error: Error) -> String {
        guard let urlError = error as? URLError else { return error.localizedDescription }
        switch urlError.code {
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return "Check that macOS trusts the DSM certificate and that its name matches the server address."
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet:
            return "Could not reach DSM. Check the server address and whether the DiskStation is awake."
        default:
            return error.localizedDescription
        }
    }
}
