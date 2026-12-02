import CryptoKit
import DiskStationCore
import Foundation
import Observation

@MainActor
@Observable
final class DownloadQueue {
    private struct Tracked: Codable, Equatable {
        let id: String
        let created: Int64
        let linkDigest: Data

        init?(_ task: DSMClient.DownloadTask) {
            guard let created = task.created, let uri = task.uri, !uri.isEmpty else { return nil }
            id = task.id
            self.created = created
            linkDigest = DownloadQueue.digest(uri)
        }
    }

    private struct Pending: Codable {
        let linkDigest: Data
        let previousIDs: Set<String>
        var checks = 0
    }

    private struct Snapshot: Codable {
        var tracked: [Tracked]
        var pending: Pending?
    }

    private let client = DSMClient()
    private var login: DSMKeychain.Login?
    private var session: DSMClient.DownloadSession?
    private var monitor: Task<Void, Never>?
    private var tracked: [Tracked] = []
    private var pending: Pending?
    private var taskStatuses: [String] = []

    private(set) var link = ""
    private(set) var defaultFolder = ""
    var code = ""
    var destination = ""
    private(set) var isWorking = false
    private(set) var requiresCode = false
    private(set) var showDestination = false
    private(set) var error: String?

    var status: String? {
        if pending != nil || taskStatuses.contains(where: { !["finished", "paused", "error", "seeding"].contains($0) }) {
            return "Downloading"
        }
        if taskStatuses.contains("finished") { return "Removing completed download…" }
        if taskStatuses.contains("seeding") { return "Seeding" }
        if taskStatuses.contains("error") { return "Download failed" }
        if taskStatuses.contains("paused") { return "Download paused" }
        return tracked.isEmpty ? nil : "Downloading"
    }

    var canPaste: Bool { login != nil && !isWorking && pending == nil }

    var canSubmit: Bool {
        canPaste
            && (!requiresCode || !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func start(for login: DSMKeychain.Login) {
        self.login = login
        defaultFolder = storageKey.flatMap { UserDefaults.standard.string(forKey: $0 + ".folder") } ?? ""
        if let key = storageKey, let data = UserDefaults.standard.data(forKey: key) {
            let decoder = JSONDecoder()
            if let snapshot = try? decoder.decode(Snapshot.self, from: data) {
                tracked = snapshot.tracked
                pending = snapshot.pending
            } else {
                // Earlier versions stored the tracked array directly.
                tracked = (try? decoder.decode([Tracked].self, from: data)) ?? []
            }
        }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                let deadline = ContinuousClock.now + .seconds(60)
                await self?.check()
                try? await ContinuousClock().sleep(until: deadline)
            }
        }
    }

    func stop() async {
        monitor?.cancel()
        monitor = nil
        let currentSession = session
        session = nil
        login = nil
        tracked = []
        pending = nil
        taskStatuses = []
        link = ""
        code = ""
        destination = ""
        defaultFolder = ""
        showDestination = false
        error = nil
        requiresCode = false
        if let currentSession { try? await client.disconnectDownloads(currentSession) }
    }

    func setDefaultFolder(_ value: String) {
        guard let key = storageKey else { return }
        defaultFolder = value.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(defaultFolder, forKey: key + ".folder")
    }

    func paste(_ value: String?) async {
        guard canPaste else { return }
        let copied = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard Self.isDownloadLink(copied) else {
            error = "Copy one HTTP, HTTPS, FTP, FTPS or magnet link, then click Paste. Encode commas as %2C."
            return
        }
        link = copied
        destination = defaultFolder
        await submit()
    }

    func cancelSubmission() {
        guard !isWorking else { return }
        link = ""
        destination = ""
        code = ""
        showDestination = false
        requiresCode = false
        error = nil
    }

    func submit() async {
        guard canSubmit, let login else { return }
        let value = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isDownloadLink(value) else {
            error = "Paste one HTTP, HTTPS, FTP or magnet link. Encode any commas in the link as %2C."
            return
        }
        isWorking = true
        defer { isWorking = false }
        error = nil
        var attemptedCreate = false

        do {
            let session = try await connect(for: login)
            let before = try await client.downloadTasks(in: session)
            let linkDigest = Self.digest(value)
            guard !before.contains(where: { $0.username == login.account && $0.uri.map(Self.digest) == linkDigest }) else {
                error = "This link is already in your Download Station queue."
                return
            }
            attemptedCreate = true
            let folder = destination.trimmingCharacters(in: .whitespacesAndNewlines)
            try await client.createDownload(value, destination: folder.isEmpty ? nil : folder, in: session)
            showDestination = false
            pending = Pending(linkDigest: linkDigest, previousIDs: Set(before.map(\.id)))
            persist()
            if link.trimmingCharacters(in: .whitespacesAndNewlines) == value { link = "" }
            try await refresh(in: session, account: login.account)
        } catch {
            report(error)
            if attemptedCreate, case DSMClient.ClientError.dsm(let number) = error,
               [402, 403, 406].contains(number) {
                showDestination = true
                switch number {
                case 402: self.error = "Download Station denied access to the destination folder."
                case 403: self.error = "The Download Station destination folder doesn’t exist."
                default: self.error = "Download Station has no default destination folder."
                }
            } else if attemptedCreate && pending == nil, !Self.isAPIRejection(error) {
                self.error = "Couldn’t confirm the submission. Check Download Station before sending the link again."
            }
        }
    }

    func reconnect() async {
        await check()
    }

    private func check() async {
        guard let login, !isWorking, pending != nil || !tracked.isEmpty,
              !requiresCode || (link.isEmpty && !code.isEmpty) else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let session = try await connect(for: login)
            try await refresh(in: session, account: login.account)
        } catch {
            if !Task.isCancelled { report(error) }
        }
    }

    private func connect(for login: DSMKeychain.Login) async throws -> DSMClient.DownloadSession {
        if let session { return session }
        guard let password = try await DSMKeychain.password(for: login) else {
            throw QueueError.passwordUnavailable
        }
        let suppliedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { code = "" }
        let session: DSMClient.DownloadSession
        do {
            session = try await client.connectDownloads(
                server: login.server, account: login.account, password: password, code: suppliedCode
            )
        } catch DSMClient.ClientError.dsm(let number) where [403, 404, 406].contains(number) {
            requiresCode = true
            throw QueueError.codeRequired
        }
        self.session = session
        requiresCode = false
        return session
    }

    private func refresh(in session: DSMClient.DownloadSession, account: String) async throws {
        let tasks = try await client.downloadTasks(in: session)
        error = nil
        if var pending {
            let matches = tasks.filter { task in
                task.username == account && !pending.previousIDs.contains(task.id)
                    && task.uri.map(Self.digest) == pending.linkDigest
            }
            if matches.count == 1, let item = matches.first.flatMap(Tracked.init) {
                tracked.append(item)
                self.pending = nil
            } else if matches.count > 1 || pending.checks >= 3 {
                self.pending = nil
                error = "The link was sent, but its queue entry couldn’t be identified. Check Download Station."
            } else {
                pending.checks += 1
                self.pending = pending
            }
            persist()
        }

        taskStatuses = []
        for item in tracked {
            let matches = tasks.filter { $0.id == item.id }
            if matches.isEmpty {
                tracked.removeAll { $0 == item }
                persist()
                continue
            }
            guard matches.count == 1, let task = matches.first,
                  task.username == account, Tracked(task) == item else {
                error = "Couldn’t verify a tracked queue entry. No removal was attempted for that entry."
                continue
            }
            if task.status == "finished" {
                do {
                    try await client.removeCompletedDownload(id: item.id, in: session)
                    tracked.removeAll { $0 == item }
                    persist()
                } catch {
                    report(error)
                    taskStatuses.append(task.status)
                }
            } else {
                taskStatuses.append(task.status)
            }
        }
    }

    private func report(_ failure: Error) {
        if case DSMClient.ClientError.dsm(let number) = failure {
            switch number {
            case 105, 402:
                error = "DSM denied access to Download Station for this account."
            case 106, 107, 119:
                session = nil
                error = "The Download Station session expired. The app can reconnect on the next check."
            default:
                error = "Download Station returned error \(number)."
            }
        } else {
            error = failure.localizedDescription
        }
    }

    private var storageKey: String? {
        guard let login else { return nil }
        let origin = "\(login.server.host()?.lowercased() ?? ""):\(login.server.port ?? 443)"
        let scope = Self.digest(origin + "\n" + login.account).base64EncodedString()
        return "downloadTasks." + scope
    }

    private func persist() {
        guard let key = storageKey, let data = try? JSONEncoder().encode(Snapshot(tracked: tracked, pending: pending)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private nonisolated static func digest(_ uri: String) -> Data { Data(SHA256.hash(data: Data(uri.utf8))) }

    private static func isAPIRejection(_ failure: Error) -> Bool {
        if case DSMClient.ClientError.dsm = failure { return true }
        return false
    }

    private static func isDownloadLink(_ link: String) -> Bool {
        guard !link.contains(","), link.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URLComponents(string: link), let scheme = url.scheme?.lowercased(),
              url.user == nil, url.password == nil else { return false }
        if scheme == "magnet" { return url.queryItems?.contains { $0.name == "xt" && !($0.value ?? "").isEmpty } == true }
        return ["http", "https", "ftp", "ftps"].contains(scheme) && !(url.host ?? "").isEmpty
    }

    private enum QueueError: LocalizedError {
        case passwordUnavailable, codeRequired
        var errorDescription: String? {
            switch self {
            case .passwordUnavailable: return "The DSM password is unavailable in Keychain. Sign out and sign in again to save it."
            case .codeRequired: return "Enter a fresh one-time code for Download Station."
            }
        }
    }
}
