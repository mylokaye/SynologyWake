import DiskStationCore
import Foundation
import Observation

@MainActor
@Observable
final class DiskStationConnection {
    private let client = DSMClient()
    let downloads = DownloadQueue()
    private var session: DSMClient.Session?
    private var passwordDraft: (login: DSMKeychain.Login, value: String)?

    var code = ""
    private(set) var isBusy = false
    private(set) var accountError: String?
    private(set) var keychainReadError: String?
    private(set) var wakeError: String?
    private(set) var wakeStatus: String?

    var isSignedIn: Bool { session != nil }

    func password(for login: DSMKeychain.Login?) -> String {
        guard let login, let draft = passwordDraft, draft.login == login else { return "" }
        return draft.value
    }

    func setPassword(_ password: String, for login: DSMKeychain.Login?) {
        guard let login else { return }
        passwordDraft = (login, password)
    }

    func loadSavedPassword(for login: DSMKeychain.Login?) async {
        guard !Task.isCancelled else { return }
        if passwordDraft?.login != login { passwordDraft = nil }
        keychainReadError = nil
        guard let login, passwordDraft == nil, !isBusy else { return }

        do {
            // Wait for changes to the server or account field to settle.
            try await Task.sleep(for: .milliseconds(300))
            guard passwordDraft == nil, !isBusy else { return }
            let saved = try await DSMKeychain.password(for: login)
            guard !Task.isCancelled, passwordDraft == nil, !isBusy, let saved else { return }
            passwordDraft = (login, saved)
        } catch {
            if !Task.isCancelled, passwordDraft == nil, !isBusy {
                keychainReadError = "Couldn’t read the saved login from Keychain. \(error.localizedDescription)"
            }
        }
    }

    func signIn(_ login: DSMKeychain.Login) async {
        let password = password(for: login)
        guard !isBusy, session == nil, !password.isEmpty else { return }
        accountError = nil
        keychainReadError = nil
        isBusy = true
        defer {
            code = ""
            isBusy = false
        }

        do {
            session = try await client.signIn(
                server: login.server.absoluteString,
                account: login.account,
                password: password,
                code: code.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            passwordDraft = nil
        } catch {
            accountError = Self.message(for: error)
            return
        }

        do {
            try await DSMKeychain.save(password, for: login)
        } catch {
            accountError = "Signed in. Couldn’t save the login to Keychain. \(error.localizedDescription)"
        }
        downloads.start(for: login)
    }

    func signOut() async {
        guard !isBusy, !downloads.isWorking, let session else { return }
        accountError = nil
        isBusy = true
        await downloads.stop()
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
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot:
            return "macOS couldn’t verify the DSM certificate. Use the HTTPS hostname listed on a trusted DSM certificate."
        case .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            return "The DSM certificate is outside its validity dates. Check your Mac’s clock and the DSM certificate."
        case .secureConnectionFailed:
            return "Could not establish a secure connection to DSM. Check the HTTPS address and port."
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet:
            return "Could not reach DSM. Check the server address and whether the DiskStation is awake."
        default:
            return error.localizedDescription
        }
    }
}
