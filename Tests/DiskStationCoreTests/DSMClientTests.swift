import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import DiskStationCore

final class DSMClientTests: XCTestCase {
    func testDownloadStationSessionCreatesListsAndRemovesOnlyTheRequestedTask() async throws {
        let link = "magnet:?xt=urn:btih:test&dn=a%2Cb"
        let client = makeClient { request in
            switch request.url?.path {
            case "/webapi/query.cgi":
                let query = URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "query" }?.value
                if query == "SYNO.DownloadStation.Task" {
                    return #"{"success":true,"data":{"SYNO.DownloadStation.Task":{"path":"DownloadStation/task.cgi","minVersion":1,"maxVersion":3}}}"#
                }
                XCTAssertEqual(query, "SYNO.API.Auth")
                return Self.catalog
            case "/webapi/entry.cgi":
                let fields = try Self.formFields(request)
                XCTAssertEqual(fields["session"], "DownloadStation")
                XCTAssertEqual(fields["method"], "login")
                return #"{"success":true,"data":{"sid":"download-sid"}}"#
            case "/webapi/DownloadStation/task.cgi":
                let fields = try Self.formFields(request)
                XCTAssertEqual(fields["_sid"], "download-sid")
                XCTAssertEqual(fields["version"], "3")
                switch fields["method"] {
                case "list":
                    XCTAssertEqual(fields["additional"], "detail")
                    XCTAssertEqual(fields["limit"], "-1")
                    return #"{"success":true,"data":{"total":1,"offset":0,"tasks":[{"id":"dbid_17","username":"me","status":"finished","additional":{"detail":{"create_time":"1700000000","uri":"magnet:?xt=urn:btih:test&dn=a%2Cb"}}}]}}"#
                case "create":
                    XCTAssertEqual(fields["uri"], link)
                    XCTAssertEqual(fields["destination"], "Downloads/Incoming Files")
                    return #"{"success":true}"#
                case "delete":
                    XCTAssertEqual(fields["force_complete"], "false")
                    if fields["id"] == "dbid_17" {
                        return #"{"success":true,"data":[{"id":"dbid_17","error":0}]}"#
                    }
                    XCTAssertEqual(fields["id"], "dbid_18")
                    return #"{"success":true,"data":[{"id":"dbid_18","error":405}]}"#
                default: throw URLError(.unsupportedURL)
                }
            default: throw URLError(.unsupportedURL)
            }
        }
        let server = try XCTUnwrap(URL(string: "https://nas.example.net"))
        let session = try await client.connectDownloads(server: server, account: "me", password: "test", code: "")
        try await client.createDownload(link, destination: "/Downloads/Incoming Files/", in: session)
        let tasks = try await client.downloadTasks(in: session)
        let task = try XCTUnwrap(tasks.first)
        XCTAssertEqual(task.status, "finished")
        XCTAssertEqual(task.created, 1_700_000_000)
        XCTAssertEqual(task.uri, link)
        try await client.removeCompletedDownload(id: task.id, in: session)
        do {
            try await client.removeCompletedDownload(id: "dbid_18", in: session)
            XCTFail("Expected failed cleanup to be reported")
        } catch DSMClient.ClientError.dsm(405) {}
    }

    #if os(macOS)
    func testHostnameDiscoveryPrefersQuickConnectLANNameAndFiltersCertificateNames() {
        let names = [
            "NAS.local", "NAS.local", "host.invalid:5001", "192.0.2.99", "*.example.com",
            "nas-account.direct.quickconnect.to", "*.nas-account.direct.quickconnect.to"
        ]
        XCTAssertEqual(DSMAddressDiscovery.candidateHostnames(names, address: "192.0.2.3"), [
            "192-0-2-3.nas-account.direct.quickconnect.to", "nas.local", "nas-account.direct.quickconnect.to"
        ])
        XCTAssertEqual(DSMAddressDiscovery.candidateHostnames(names, address: "2001:db8::1"), [
            "nas.local", "nas-account.direct.quickconnect.to"
        ])
    }
    #endif

    func testBuildsLoginURLFromIPAddressAndPreservesCustomPort() throws {
        XCTAssertEqual(try DSMClient.loginURL(for: " 192.168.1.2 ").absoluteString, "https://192.168.1.2:5001")
        XCTAssertEqual(try DSMClient.loginURL(for: "2001:db8::2").absoluteString, "https://[2001:db8::2]:5001")
        XCTAssertEqual(
            try DSMClient.loginURL(for: "https://nas.example.net:8443").absoluteString,
            "https://nas.example.net:8443"
        )
        XCTAssertThrowsError(try DSMClient.loginURL(for: "192.168.1.999"))
    }

    func testDiscoversAuthEndpointAndSignsInAndOut() async throws {
        let client = makeClient { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "nas.example.net")
            XCTAssertEqual(url.port, 5001)
            switch url.path {
            case "/webapi/query.cgi":
                XCTAssertEqual(request.httpMethod, "GET")
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                XCTAssertEqual(query?.first { $0.name == "query" }?.value, "SYNO.API.Auth")
                return Self.catalog
            case "/webapi/entry.cgi":
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertNil(url.query)
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
                let fields = try Self.formFields(request)
                XCTAssertEqual(fields["version"], "6")
                XCTAssertEqual(fields["api"], "SYNO.API.Auth")
                XCTAssertNil(fields["session"])
                switch fields["method"] {
                case "login":
                    XCTAssertEqual(fields["account"], "a+b")
                    XCTAssertEqual(fields["passwd"], "a& b=☃%+")
                    XCTAssertEqual(fields["otp_code"], "012345")
                    XCTAssertEqual(fields["format"], "sid")
                    return #"{"success":true,"data":{"sid":"mock+sid"}}"#
                case "logout":
                    XCTAssertEqual(fields["_sid"], "mock+sid")
                    XCTAssertNil(fields["passwd"])
                    return #"{"success":true}"#
                default:
                    throw URLError(.badServerResponse)
                }
            default:
                throw URLError(.unsupportedURL)
            }
        }

        let session = try await client.signIn(
            server: "https://nas.example.net:5001/", account: "a+b", password: "a& b=☃%+", code: "012345"
        )
        try await client.signOut(session)
    }

    func testReportsTwoFactorChallenge() async throws {
        let client = makeClient { request in
            if request.httpMethod == "GET" { return Self.catalog }
            XCTAssertNil(try Self.formFields(request)["otp_code"])
            return #"{"success":false,"error":{"code":403}}"#
        }
        do {
            _ = try await client.signIn(server: "https://nas.example.net", account: "name", password: "test", code: "")
            XCTFail("Expected a DSM two-factor error")
        } catch DSMClient.ClientError.dsm(403) {}
    }

    func testRejectsInsecureServerAndUntrustedDiscoveryPath() async throws {
        let client = makeClient { request in
            XCTAssertEqual(request.httpMethod, "GET")
            return #"{"success":true,"data":{"SYNO.API.Auth":{"path":"../entry.cgi","minVersion":1,"maxVersion":7}}}"#
        }

        do {
            _ = try await client.signIn(server: "http://nas.example.net", account: "name", password: "test", code: "")
            XCTFail("Expected HTTPS validation")
        } catch DSMClient.ClientError.invalidServer {}

        do {
            _ = try await client.signIn(server: "https://nas.example.net", account: "name", password: "test", code: "")
            XCTFail("Expected discovery path validation")
        } catch DSMClient.ClientError.unsupportedAuth {}
    }

    private static let catalog = #"{"success":true,"data":{"SYNO.API.Auth":{"path":"entry.cgi","minVersion":1,"maxVersion":7}}}"#

    private static func formFields(_ request: URLRequest) throws -> [String: String] {
        let body = try request.httpBody ?? readBodyStream(XCTUnwrap(request.httpBodyStream))
        var components = URLComponents()
        components.percentEncodedQuery = String(decoding: body, as: UTF8.self)
        return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    private static func readBodyStream(_ stream: InputStream) throws -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { return data }
            guard count > 0 else { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    private func makeClient(handler: @escaping (URLRequest) throws -> String) -> DSMClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        StubProtocol.handler = handler
        return DSMClient(transport: URLSession(configuration: configuration))
    }
}

private final class StubProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> String)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let handler = try XCTUnwrap(Self.handler)
            let url = try XCTUnwrap(request.url)
            let body = Data(try handler(request).utf8)
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
            ))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
