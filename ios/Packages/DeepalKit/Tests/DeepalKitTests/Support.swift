import Foundation
import Synchronization
@testable import DeepalKit

/// Loads the real service responses saved in ios/Fixtures.
enum Fixtures {
    static func data(_ name: String, file: StaticString = #filePath) throws -> Data {
        var url = URL(fileURLWithPath: "\(file)")
        for _ in 0..<5 { url.deleteLastPathComponent() } // file, DeepalKitTests, Tests, DeepalKit, Packages -> ios
        return try Data(contentsOf: url.appendingPathComponent("Fixtures/\(name)"))
    }

    static func state() throws -> ServiceState { try JSONDecoder().decode(ServiceState.self, from: data("state.json")) }
}

final class Recorder: @unchecked Sendable {
    private let box = Mutex<[URLRequest]>([])
    func add(_ r: URLRequest) { box.withLock { $0.append(r) } }
    var requests: [URLRequest] { box.withLock { $0 } }
    var last: URLRequest? { requests.last }
}

/// Answers every request from a closure registered per host, so tests can run in parallel and never touch a network.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    static let handlers = Mutex<[String: Handler]>([:])

    static func register(host: String, _ handler: @escaping Handler) {
        handlers.withLock { $0[host] = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let host = request.url?.host, let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

func stubClient(status: Int = 200, body: String = "{}", recorder: Recorder? = nil) -> APIClient {
    let host = "stub-\(UUID().uuidString.lowercased()).invalid"
    StubURLProtocol.register(host: host) { request in
        recorder?.add(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }
    return APIClient(config: ServiceConfig(baseURL: URL(string: "https://\(host)")!, token: "secret-token"), session: stubSession())
}

func failingClient(_ error: URLError.Code) -> APIClient {
    let host = "stub-\(UUID().uuidString.lowercased()).invalid"
    StubURLProtocol.register(host: host) { _ in throw URLError(error) }
    return APIClient(config: ServiceConfig(baseURL: URL(string: "https://\(host)")!, token: "t"), session: stubSession())
}

func stubSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubURLProtocol.self]
    return URLSession(configuration: config)
}

/// URLProtocol sees uploads as a stream, not httpBody.
func bodyObject(of request: URLRequest) -> NSDictionary? {
    var data = Data()
    if let body = request.httpBody {
        data = body
    } else if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
    }
    return (try? JSONSerialization.jsonObject(with: data)) as? NSDictionary
}

func encodedObject(_ request: CommandRequest) throws -> NSDictionary {
    let data = try JSONEncoder().encode(request)
    return try JSONSerialization.jsonObject(with: data) as! NSDictionary
}
