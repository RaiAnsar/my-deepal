import Foundation

public enum APIError: Error, Equatable, Sendable {
    /// No service URL or token saved yet.
    case notConfigured
    /// 401: the token is wrong.
    case unauthorized
    /// 502 (or a service-side refusal) with the service's own message.
    case service(message: String?)
    /// Any other non-2xx status.
    case http(status: Int)
    /// The answer was not the JSON we expected.
    case decoding
    /// No connection, timeout, bad host.
    case network(String)
    /// A 200 that carries {error, message}: bad_pin, pin_rejected, bad_token, no_pending_login.
    case rejected(code: String, message: String?)
}

extension APIError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Set the service address and token in Settings."
        case .unauthorized: "The service did not accept the app token. Check it in Settings."
        case let .service(message): message ?? "The service could not complete that."
        case let .http(status): "The service answered with an unexpected status (\(status))."
        case .decoding: "The service sent something the app could not read."
        case let .network(text): text
        case let .rejected(code, message):
            switch code {
            case "bad_pin": "The PIN must be exactly 6 digits."
            case "pin_rejected": message ?? "The car did not accept that PIN."
            case "no_pending_login": "Ask for a new code first."
            default: message ?? "The service refused that (\(code))."
            }
        }
    }
}

public struct ServiceConfig: Sendable, Equatable {
    public static let communityURL = URL(string: "https://deepal.raiansar.workers.dev/community")!
    public static let onboarding = ServiceConfig(baseURL: communityURL, token: "")
    public var baseURL: URL
    public var token: String
    public var localScope: String?

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }
}

/// A thin async client of the Deepal service. The URLSession is injected so tests can stub it.
public struct APIClient: Sendable {
    public let config: ServiceConfig
    private let session: URLSession

    public init(config: ServiceConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public struct SignIn: Decodable, Sendable {
        public let state: ServiceState
        public let access: String
        public let localScope: String
    }

    public func signIn(code: String, challenge: String) async throws -> SignIn {
        struct Verification: Encodable { let code: String; let challenge: String }
        return try await send("POST", "v1/login/verify", body: Verification(code: code, challenge: challenge),
                              timeout: 70, rejectsErrorBody: true)
    }

    public func signOut() async throws {
        let ack: Ack = try await send("POST", "v1/logout", body: [String: String](), timeout: 90, rejectsErrorBody: true)
        guard ack.ok == true else { throw APIError.decoding }
    }

    // MARK: Endpoints

    public func state() async throws -> ServiceState {
        try await send("GET", "v1/state")
    }

    /// Ask for a passive status check only when the dashboard is visible.
    public func foregroundState() async throws -> ServiceState {
        guard config.baseURL == ServiceConfig.communityURL else { return try await state() }
        return try await send("GET", "v1/state", query: [URLQueryItem(name: "foreground", value: "1")])
    }

    /// Reads the Worker's saved report only. Verify the account/car scope before display.
    func widgetState() async throws -> ServiceState {
        let report: WidgetResponse = try await send("GET", "v1/state", timeout: 8)
        if config.baseURL == ServiceConfig.communityURL {
            guard let scope = config.localScope, report.localScope == scope else { throw APIError.unauthorized }
        }
        return report.state
    }

    private struct WidgetResponse: Decodable {
        let state: ServiceState
        let localScope: String?

        init(from decoder: Decoder) throws {
            state = try ServiceState(from: decoder)
            localScope = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .localScope)
        }

        enum CodingKeys: CodingKey { case localScope }
    }

    /// Returns the service's answer. A refusal that still carries {ok:false,...} comes back as a response, not a throw.
    public func command(_ command: Command, waitSeconds: Int? = nil) async throws -> CommandResponse {
        if config.baseURL == ServiceConfig.communityURL && command.protectedAction != nil {
            throw APIError.service(message: "Open My Deepal to confirm this action with biometrics.")
        }
        let wait = waitSeconds ?? 45
        let request = CommandRequest(command, waitSeconds: waitSeconds)
        // The service holds the request while it waits for the car; give the connection longer than that.
        return try await send("POST", "v1/command", body: request, timeout: TimeInterval(wait) + 20, passThroughOK: true)
    }

    public func registerDevice(token: String, environment: String, liveActivityStartToken: String? = nil) async throws {
        struct Body: Encodable { var token: String; var environment: String; var liveActivityStartToken: String? }
        let _: Ack = try await send("POST", "v1/devices", body: Body(token: token, environment: environment, liveActivityStartToken: liveActivityStartToken), rejectsErrorBody: true)
    }

    public func registerLiveActivity(token: String, environment: String? = nil, deviceToken: String? = nil) async throws {
        struct Body: Encodable { var token: String; var environment: String?; var deviceToken: String? }
        let body = Body(token: token, environment: environment, deviceToken: config.baseURL == ServiceConfig.communityURL ? nil : deviceToken)
        let _: Ack = try await send("POST", "v1/live-activity", body: body, rejectsErrorBody: true)
    }

    public func history() async throws -> [EnergyReading] {
        try await send("GET", "v1/history", query: [URLQueryItem(name: "limit", value: "400")])
    }

    public func events(limit: Int = 50) async throws -> [ServiceEvent] {
        try await send("GET", "v1/events", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public func settings() async throws -> ServiceSettings {
        try await send("GET", "v1/settings")
    }

    public func settings(timeout: TimeInterval) async throws -> ServiceSettings {
        try await send("GET", "v1/settings", timeout: timeout)
    }

    public func updateSettings(_ patch: SettingsPatch) async throws -> ServiceSettings {
        try await send("PUT", "v1/settings", body: patch)
    }

    public struct ControlChallenge: Decodable, Sendable {
        public let challenge: String
        public let needsPin: Bool
        public let requestId: String?

        fileprivate var valid: Bool {
            challenge.utf8.count == 64 && challenge.allSatisfy { $0.isASCII && $0.isHexDigit }
        }
    }

    public func challenge(for action: ProtectedAction, publicKey: String) async throws -> ControlChallenge {
        guard config.baseURL == ServiceConfig.communityURL, !config.token.isEmpty else { throw APIError.notConfigured }
        let ticket: ControlChallenge = try await send("POST", "v1/control/challenge",
            body: ["action": action.rawValue, "publicKey": publicKey], rejectsErrorBody: true)
        guard ticket.valid, action != .setup || ticket.needsPin else { throw APIError.decoding }
        return ticket
    }

    public struct ControlRenewal: Error {
        public let ticket: ControlChallenge
    }

    private struct ControlReply: Decodable {
        let response: CommandResponse?
        let error: String?
        let renewal: ControlChallenge?

        private enum CodingKeys: CodingKey { case ok, error, result, renewal }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            error = try fields.decodeIfPresent(String.self, forKey: .error)
            response = error == nil ? try CommandResponse(from: decoder) : nil
            if error == "pin_required", try fields.decodeIfPresent(Bool.self, forKey: .ok) == false,
               !fields.contains(.result) {
                renewal = try fields.decodeIfPresent(ControlChallenge.self, forKey: .renewal)
            } else { renewal = nil }
        }
    }

    public func confirmControl(_ ticket: ControlChallenge, signature: String, safeCode: String) async throws -> CommandResponse {
        guard config.baseURL == ServiceConfig.communityURL, !config.token.isEmpty,
              (ticket.needsPin ? Data(base64Encoded: safeCode)?.count == 256 : safeCode.isEmpty)
        else { throw APIError.decoding }
        let reply: ControlReply = try await send("POST", "v1/control/confirm", body: ["challenge": ticket.challenge,
            "signature": signature, "safeCode": safeCode], timeout: 85)
        if let response = reply.response { return response }
        if !ticket.needsPin, let next = reply.renewal, next.needsPin, next.valid,
           next.challenge != ticket.challenge, let id = next.requestId, !id.isEmpty, id != ticket.requestId {
            throw ControlRenewal(ticket: next)
        }
        throw APIError.rejected(code: reply.error ?? "failed", message: nil)
    }

    public func setPIN(_ pin: String) async throws {
        guard config.baseURL != ServiceConfig.communityURL else { throw APIError.notConfigured }
        struct Body: Encodable { var pin: String }
        let _: Ack = try await send("PUT", "v1/pin", body: Body(pin: pin), rejectsErrorBody: true)
    }

    public func requestLoginCode(email: String) async throws {
        struct Body: Encodable { var email: String }
        let _: Ack = try await send("POST", "v1/login/request", body: Body(email: email), rejectsErrorBody: true)
    }

    public enum LoginContact: Sendable {
        case email(String)
        case phone(String)
    }

    public func requestLoginCode(email: String, region: AccountRegion) async throws -> String {
        try await requestLoginCode(contact: .email(email), region: region)
    }

    public func requestLoginCode(contact: LoginContact, region: AccountRegion) async throws -> String {
        struct Body: Encodable {
            var email: String?
            var phone: String?
            let region: AccountRegion
        }
        var body = Body(region: region)
        switch contact {
        case .email(let email): body.email = email
        case .phone(let phone): body.phone = phone
        }
        let ack: Ack = try await send("POST", "v1/login/request", body: body, rejectsErrorBody: true)
        guard let id = ack.challenge, !id.isEmpty else { throw APIError.service(message: "Update your service to use regional sign-in.") }
        return id
    }

    public func verifyLogin(code: String, challenge: String? = nil) async throws -> ServiceState {
        struct Body: Encodable { var code: String; var challenge: String? }
        return try await send("POST", "v1/login/verify", body: Body(code: code, challenge: challenge), timeout: 60, rejectsErrorBody: true)
    }

    /// POST /v1/poll: re-read the car without waking it.
    public func poll() async throws -> ServiceState {
        try await send("POST", "v1/poll", timeout: 60)
    }

    // MARK: Plumbing

    struct Ack: Decodable {
        var ok: Bool?
        var push: Bool?
        var challenge: String?
    }

    private struct ErrorBody: Decodable {
        var error: String?
        var message: String?
    }

    private struct OKProbe: Decodable { var ok: Bool }

    private func makeRequest(_ method: String, _ path: String, query: [URLQueryItem], body: (any Encodable)?, timeout: TimeInterval) throws -> URLRequest {
        var components = URLComponents(url: config.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw APIError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if config.baseURL == ServiceConfig.communityURL {
            request.setValue("ios", forHTTPHeaderField: "X-My-Deepal-Client")
            request.httpShouldHandleCookies = false
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        if !config.token.isEmpty { request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }
        return request
    }

    private func send<T: Decodable>(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: (any Encodable)? = nil,
        timeout: TimeInterval = 30, rejectsErrorBody: Bool = false, passThroughOK: Bool = false
    ) async throws -> T {
        let request = try makeRequest(method, path, query: query, body: body, timeout: timeout)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: config.baseURL == ServiceConfig.communityURL ? NoRedirect() : nil)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw APIError.network(Self.describe(error))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.decoding }

        switch http.statusCode {
        case 200..<300:
            if rejectsErrorBody, let e = try? JSONDecoder().decode(ErrorBody.self, from: data), let code = e.error {
                throw APIError.rejected(code: code, message: e.message)
            }
            return try decode(data)
        case 401:
            throw APIError.unauthorized
        default:
            if path.hasPrefix("v1/control/"), http.statusCode == 409,
               (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error == "busy" {
                throw APIError.rejected(code: "busy", message: nil)
            }
            // A command refusal still has the {ok:false,...} shape; hand that back to the caller to word.
            if passThroughOK, (try? JSONDecoder().decode(OKProbe.self, from: data)) != nil, let value: T = try? decode(data) {
                return value
            }
            if let e = try? JSONDecoder().decode(ErrorBody.self, from: data), http.statusCode == 502 || e.message != nil {
                throw APIError.service(message: e.message)
            }
            if http.statusCode == 502 { throw APIError.service(message: nil) }
            throw APIError.http(status: http.statusCode)
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    private static func describe(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: "No internet connection."
        case .timedOut: "The service took too long to answer."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: "Could not reach the service. Check the address in Settings."
        case .secureConnectionFailed, .serverCertificateUntrusted: "Could not make a secure connection to the service."
        default: error.localizedDescription
        }
    }
}

private struct AnyEncodable: Encodable {
    let wrapped: any Encodable
    init(_ wrapped: any Encodable) { self.wrapped = wrapped }
    func encode(to encoder: any Encoder) throws { try wrapped.encode(to: encoder) }
}

public extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
