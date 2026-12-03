import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct DSMClient {
    private struct APIInfo: Decodable {
        let path: String
        let minVersion: Int
        let maxVersion: Int
    }

    private struct Login: Decodable {
        let sid: String
    }

    private struct Empty: Decodable {
        init(from decoder: Decoder) throws {}
    }

    private struct Response<Payload: Decodable>: Decodable {
        struct Failure: Decodable { let code: Int }
        let success: Bool
        let data: Payload?
        let error: Failure?
    }

    public struct Session {
        public let server: URL
        fileprivate let endpoint: URL
        fileprivate let version: Int
        fileprivate let sid: String
        fileprivate let scope: String?
    }

    public enum ClientError: LocalizedError {
        case invalidServer, invalidResponse, unsupportedAuth
        case http(Int), dsm(Int)

        public var errorDescription: String? {
            switch self {
            case .invalidServer:
                return "Enter the DiskStation IP address or a DSM HTTPS URL."
            case .invalidResponse:
                return "DSM returned an unexpected response. Check the server address and port."
            case .unsupportedAuth:
                return "This DSM server does not advertise a supported login API."
            case .http(let status):
                return "DSM returned HTTP \(status). Check the server address and port."
            case .dsm(400):
                return "DSM rejected the account name or password."
            case .dsm(401):
                return "This DSM account is disabled."
            case .dsm(402):
                return "DSM denied permission for the app’s sign-in request (402)."
            case .dsm(403):
                return "DSM requires a one-time code. Enter it and sign in again."
            case .dsm(404):
                return "DSM rejected the one-time code."
            case .dsm(let code):
                return "DSM returned error \(code)."
            }
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private let transport: URLSession
    private static let authAPI = "SYNO.API.Auth"

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        transport = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    init(transport: URLSession) {
        self.transport = transport
    }

    public func signIn(server: String, account: String, password: String, code: String) async throws -> Session {
        try await signIn(server: server, account: account, password: password, code: code, scope: nil)
    }

    private func signIn(server: String, account: String, password: String, code: String, scope: String?) async throws -> Session {
        let root = try Self.loginURL(for: server)
        let api = try await apiInfo(Self.authAPI, at: root)
        guard api.minVersion > 0,
              min(api.maxVersion, 6) >= max(api.minVersion, 3),
              api.path.range(of: #"^[A-Za-z0-9_-]+\.cgi$"#, options: .regularExpression) != nil else {
            throw ClientError.unsupportedAuth
        }
        let version = min(api.maxVersion, 6)
        let endpoint = root.appendingPathComponent("webapi").appendingPathComponent(api.path)
        var fields = [
            ("api", Self.authAPI), ("version", String(version)), ("method", "login"),
            ("format", "sid"), ("account", account), ("passwd", password)
        ]
        if let scope { fields.append(("session", scope)) }
        if !code.isEmpty { fields.append(("otp_code", code)) }
        let login: Response<Login> = try await request(Self.formRequest(endpoint, fields: fields))
        guard let sid = login.data?.sid, !sid.isEmpty else { throw ClientError.invalidResponse }
        return Session(server: root, endpoint: endpoint, version: version, sid: sid, scope: scope)
    }

    private func apiInfo(_ name: String, at root: URL) async throws -> APIInfo {
        let infoURL = root.appendingPathComponent("webapi").appendingPathComponent("query.cgi")
        guard var query = URLComponents(url: infoURL, resolvingAgainstBaseURL: false) else {
            throw ClientError.invalidServer
        }
        query.queryItems = [
            URLQueryItem(name: "api", value: "SYNO.API.Info"),
            URLQueryItem(name: "version", value: "1"),
            URLQueryItem(name: "method", value: "query"),
            URLQueryItem(name: "query", value: name)
        ]
        guard let url = query.url else { throw ClientError.invalidServer }
        let catalog: Response<[String: APIInfo]> = try await request(URLRequest(url: url))
        guard let api = catalog.data?[name] else { throw ClientError.unsupportedAuth }
        return api
    }

    public func signOut(_ session: Session) async throws {
        var fields = [
            ("api", Self.authAPI), ("version", String(session.version)), ("method", "logout"),
            ("_sid", session.sid)
        ]
        if let scope = session.scope { fields.append(("session", scope)) }
        let _: Response<Empty> = try await request(Self.formRequest(session.endpoint, fields: fields))
    }

    public static func loginURL(for input: String) throws -> URL {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        if inet_pton(AF_INET, input, &ipv4) == 1, let url = URL(string: "https://\(input):5001") {
            return url
        }
        if inet_pton(AF_INET6, input, &ipv6) == 1, let url = URL(string: "https://[\(input)]:5001") {
            return url
        }

        guard let components = URLComponents(string: input),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let url = components.url else {
            throw ClientError.invalidServer
        }
        if let port = components.port, !(1...65535).contains(port) {
            throw ClientError.invalidServer
        }
        return url
    }

    private static func formRequest(_ url: URL, fields: [(String, String)]) -> URLRequest {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let body = fields.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")
        }.joined(separator: "&")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return request
    }

    private func request<Payload: Decodable>(_ request: URLRequest) async throws -> Response<Payload> {
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ClientError.http(http.statusCode) }
        guard let result = try? JSONDecoder().decode(Response<Payload>.self, from: data) else {
            throw ClientError.invalidResponse
        }
        if !result.success {
            guard let code = result.error?.code else { throw ClientError.invalidResponse }
            throw ClientError.dsm(code)
        }
        return result
    }
}

extension DSMClient {
    public struct DownloadSession {
        fileprivate let auth: Session
        fileprivate let endpoint: URL
    }

    public struct DownloadTask: Decodable {
        public let id: String
        public let username: String?
        public let status: String
        private let additional: Additional?

        public var uri: String? { additional?.detail?.uri }
        public var created: Int64? { additional?.detail?.created }

        private struct Additional: Decodable {
            let detail: Detail?
        }

        private struct Detail: Decodable {
            let uri: String?
            let created: Int64?

            enum CodingKeys: String, CodingKey { case uri, created = "create_time" }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                uri = try values.decodeIfPresent(String.self, forKey: .uri)
                created = (try? values.decode(Int64.self, forKey: .created))
                    ?? (try? values.decode(String.self, forKey: .created)).flatMap(Int64.init)
            }
        }

        enum CodingKeys: String, CodingKey { case id, username, status, additional }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            username = try? values.decode(String.self, forKey: .username)
            status = try values.decode(String.self, forKey: .status)
            additional = try values.decodeIfPresent(Additional.self, forKey: .additional)
        }
    }

    private struct DownloadList: Decodable {
        let total: Int
        let offset: Int
        let tasks: [DownloadTask]
    }

    private struct DeleteResult: Decodable {
        let id: String
        let error: Int
    }

    private static let downloadAPI = "SYNO.DownloadStation.Task"

    public func connectDownloads(server: URL, account: String, password: String, code: String) async throws -> DownloadSession {
        let root = try Self.loginURL(for: server.absoluteString)
        let api = try await apiInfo(Self.downloadAPI, at: root)
        guard api.minVersion <= 3, api.maxVersion >= 3,
              api.path.range(of: #"^(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.cgi$"#, options: .regularExpression) != nil else {
            throw ClientError.unsupportedAuth
        }
        let auth = try await signIn(server: root.absoluteString, account: account, password: password, code: code, scope: "DownloadStation")
        let endpoint = root.appendingPathComponent("webapi").appendingPathComponent(api.path)
        return DownloadSession(auth: auth, endpoint: endpoint)
    }

    public func disconnectDownloads(_ session: DownloadSession) async throws {
        try await signOut(session.auth)
    }

    public func downloadTasks(in session: DownloadSession) async throws -> [DownloadTask] {
        let result: Response<DownloadList> = try await downloadRequest(
            "list", fields: [("limit", "-1"), ("additional", "detail")], in: session
        )
        guard let list = result.data, list.offset == 0, list.total == list.tasks.count else {
            throw ClientError.invalidResponse
        }
        return list.tasks
    }

    public static func downloadFolder(_ input: String) -> String {
        let path = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // Only a blank entry selects DSM's default. Keep an explicit root invalid.
        return folder.isEmpty ? path : folder
    }

    public func createDownload(_ uri: String, destination: String? = nil, in session: DownloadSession) async throws {
        var fields = [("uri", uri)]
        if let destination {
            let folder = Self.downloadFolder(destination)
            if !folder.isEmpty { fields.append(("destination", folder)) }
        }
        let _: Response<Empty> = try await downloadRequest("create", fields: fields, in: session)
    }

    public func removeCompletedDownload(id: String, in session: DownloadSession) async throws {
        guard id.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw ClientError.invalidResponse
        }
        let result: Response<[DeleteResult]> = try await downloadRequest(
            "delete", fields: [("id", id), ("force_complete", "false")], in: session
        )
        guard let actions = result.data, actions.count == 1, let action = actions.first, action.id == id else {
            throw ClientError.invalidResponse
        }
        guard action.error == 0 else { throw ClientError.dsm(action.error) }
    }

    private func downloadRequest<Payload: Decodable>(
        _ method: String, fields: [(String, String)], in session: DownloadSession
    ) async throws -> Response<Payload> {
        let parameters = [
            ("api", Self.downloadAPI), ("version", "3"), ("method", method), ("_sid", session.auth.sid)
        ] + fields
        return try await request(Self.formRequest(session.endpoint, fields: parameters))
    }
}
