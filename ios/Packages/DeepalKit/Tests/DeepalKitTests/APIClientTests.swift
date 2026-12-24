import Foundation
import Testing
@testable import DeepalKit

@Suite struct APIClientTests {
    @Test func communityUsesIsolatedSession() async throws {
        let recorder = Recorder()
        let config = ServiceConfig.onboarding
        StubURLProtocol.register(host: config.baseURL.host!) { request in
            recorder.add(request)
            if request.url?.lastPathComponent == "state" {
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                        Data(#"{"session":"ok","localScope":"owner-car"}"#.utf8))
            }
            if request.url?.lastPathComponent == "confirm" {
                return (HTTPURLResponse(url: request.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!,
                        Data(#"{"error":"busy"}"#.utf8))
            }
            let data = request.url?.lastPathComponent == "verify"
                ? #"{"state":{"session":"ok"},"access":"only-this-grant","localScope":"owner-car"}"# : #"{"ok":true}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(data.utf8))
        }
        let login = APIClient(config: config, session: stubSession())
        let result = try await login.signIn(code: "123456", challenge: "test")
        #expect(result.localScope == "owner-car")
        let first = try #require(recorder.last)
        #expect(first.url?.path == "/community/v1/login/verify")
        #expect(first.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(first.value(forHTTPHeaderField: "X-My-Deepal-Client") == "ios")
        #expect(!first.httpShouldHandleCookies)
        let active = ServiceConfig(baseURL: config.baseURL, token: result.access)
        var scoped = active
        scoped.localScope = result.localScope
        let widget = try await APIClient(config: scoped, session: stubSession()).widgetState()
        #expect(widget.session == .ok)
        #expect(recorder.last?.url?.path == "/community/v1/state")
        scoped.localScope = "different-car"
        let other = scoped
        await #expect(throws: APIError.unauthorized) {
            try await APIClient(config: other, session: stubSession()).widgetState()
        }
        let ticket = try JSONDecoder().decode(APIClient.ControlChallenge.self, from: Data(
            #"{"challenge":"test","needsPin":false,"requestId":"correlation"}"#.utf8))
        #expect(ticket.requestId == "correlation")
        await #expect(throws: APIError.rejected(code: "busy", message: nil)) {
            try await APIClient(config: active, session: stubSession()).confirmControl(ticket, signature: "test", safeCode: "")
        }
        try await APIClient(config: active, session: stubSession()).signOut()
        #expect(recorder.last?.url?.path == "/community/v1/logout")
        #expect(recorder.last?.value(forHTTPHeaderField: "Authorization") == "Bearer only-this-grant")
    }

    @Test func stateRequestCarriesTheBearerToken() async throws {
        let rec = Recorder()
        let client = stubClient(body: String(decoding: try Fixtures.data("state.json"), as: UTF8.self), recorder: rec)
        let state = try await client.state()
        #expect(state.battery?.percent == 68)
        let req = try #require(rec.last)
        #expect(req.httpMethod == "GET")
        #expect(req.url?.path == "/v1/state")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")
    }

    @Test func unauthorizedMapsToUnauthorized() async {
        let client = stubClient(status: 401, body: #"{"error":"unauthorized"}"#)
        await #expect(throws: APIError.unauthorized) { try await client.state() }
        await #expect(throws: APIError.unauthorized) { try await client.command(.find) }
    }

    @Test func badGatewayCarriesTheServiceMessage() async {
        let client = stubClient(status: 502, body: #"{"error":"failed","message":"Changan refused the request"}"#)
        await #expect(throws: APIError.service(message: "Changan refused the request")) { try await client.state() }
        await #expect(throws: APIError.service(message: "Changan refused the request")) { try await client.command(.flash) }
    }

    @Test func badGatewayWithoutABody() async {
        let client = stubClient(status: 502, body: "<html>Bad gateway</html>")
        await #expect(throws: APIError.service(message: nil)) { try await client.state() }
    }

    @Test func badJSONMapsToDecoding() async {
        let garbage = stubClient(status: 200, body: "this is not json")
        await #expect(throws: APIError.decoding) { try await garbage.state() }
        let wrongShape = stubClient(status: 200, body: #"{"battery":"lots"}"#)
        await #expect(throws: APIError.decoding) { try await wrongShape.state() }
        let events = stubClient(status: 200, body: #"{"not":"an array"}"#)
        await #expect(throws: APIError.decoding) { try await events.events() }
    }

    @Test func otherStatusCodes() async {
        let client = stubClient(status: 503, body: #"{"error":"not_configured"}"#)
        await #expect(throws: APIError.http(status: 503)) { try await client.state() }
        let notFound = stubClient(status: 404, body: "")
        await #expect(throws: APIError.http(status: 404)) { try await notFound.settings() }
    }

    @Test func connectionFailuresAreNetworkErrors() async {
        let client = failingClient(.notConnectedToInternet)
        await #expect(throws: APIError.network("No internet connection.")) { try await client.state() }
        let slow = failingClient(.timedOut)
        await #expect(throws: APIError.network("The service took too long to answer.")) { try await slow.state() }
    }

    @Test func commandPostsTheEncodedBody() async throws {
        let rec = Recorder()
        let client = stubClient(body: #"{"ok":true,"result":"success","state":{"session":"ok","locked":true}}"#, recorder: rec)
        let response = try await client.command(.climate(on: true, tempC: 26), waitSeconds: 20)
        #expect(response.isDone)
        #expect(response.state?.locked == true)
        let req = try #require(rec.last)
        #expect(req.httpMethod == "POST")
        #expect(req.url?.path == "/v1/command")
        #expect(req.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(bodyObject(of: req) == ["type": "climate", "on": true, "tempC": 26, "waitSeconds": 20])
        // The connection outlives the wait the service is told about.
        #expect(req.timeoutInterval > 20)
    }

    @Test func aRefusedCommandStillComesBackAsAResponse() async throws {
        let client = stubClient(status: 409, body: #"{"ok":false,"error":"pin_required","message":"Save the PIN first"}"#)
        let r = try await client.command(.trunk(open: true))
        #expect(!r.ok)
        #expect(r.error == .pinRequired)
        let cooldown = stubClient(status: 200, body: #"{"ok":false,"result":"cooldown","message":"Woken 1 min ago"}"#)
        #expect(try await cooldown.command(.refresh).result == .cooldown)
    }

    @Test func settingsPatchSendsOnlyWhatChanged() async throws {
        let rec = Recorder()
        let client = stubClient(body: String(decoding: try Fixtures.data("settings.json"), as: UTF8.self), recorder: rec)
        let result = try await client.updateSettings(SettingsPatch(alerts: ["low_fuel": false], heatC: 24))
        #expect(result.heatC == 26) // the service's answer wins; the app takes it as is
        let req = try #require(rec.last)
        #expect(req.httpMethod == "PUT")
        #expect(bodyObject(of: req) == ["alerts": ["low_fuel": false], "heatC": 24])
    }

    @Test func eventsRequestAsksForTheLimit() async throws {
        let rec = Recorder()
        let client = stubClient(body: #"[{"t":5,"id":"a","title":"A","body":"b","urgent":true}]"#, recorder: rec)
        let events = try await client.events(limit: 10)
        #expect(events.first?.isUrgent == true)
        #expect(rec.last?.url?.query == "limit=10")
    }

    @Test func pinErrorsInA200AreRejections() async throws {
        let bad = stubClient(body: #"{"error":"bad_pin"}"#)
        await #expect(throws: APIError.rejected(code: "bad_pin", message: nil)) { try await bad.setPIN("12") }
        let refused = stubClient(body: #"{"error":"pin_rejected","message":"Wrong PIN"}"#)
        await #expect(throws: APIError.rejected(code: "pin_rejected", message: "Wrong PIN")) { try await refused.setPIN("123456") }
        let rec = Recorder()
        let good = stubClient(body: #"{"ok":true}"#, recorder: rec)
        try await good.setPIN("123456")
        #expect(rec.last?.httpMethod == "PUT")
        #expect(bodyObject(of: try #require(rec.last)) == ["pin": "123456"])
    }

    @Test func regionalLoginBindsVerification() async throws {
        let rec = Recorder()
        let client = stubClient(body: #"{"ok":true,"challenge":"attempt"}"#, recorder: rec)
        let region = AccountRegion(country: "PK", environment: "release_ase")
        let id = try await client.requestLoginCode(email: "a@b.c", region: region)
        #expect(id == "attempt")
        #expect(bodyObject(of: try #require(rec.last))?["region"] as? [String:String] == ["country":"PK","environment":"release_ase"])
        let sms = try await client.requestLoginCode(contact: .phone("+92 300 1234567"), region: region)
        #expect(sms == "attempt")
        let smsRequest = try #require(rec.last)
        let payload = try #require(bodyObject(of: smsRequest))
        #expect(payload["phone"] as? String == "+92 300 1234567")
        #expect(payload["email"] == nil)
        #expect((payload["region"] as? [String:String])?["country"] == "PK")
        let verify = stubClient(body: #"{"session":"ok"}"#, recorder: rec)
        _ = try await verify.verifyLogin(code: "123456", challenge: id)
        #expect(bodyObject(of: try #require(rec.last))?["challenge"] as? String == "attempt")
    }

    @Test func loginFlow() async throws {
        let rec = Recorder()
        let request = stubClient(body: #"{"ok":true}"#, recorder: rec)
        try await request.requestLoginCode(email: "a@b.c")
        #expect(rec.last?.url?.path == "/v1/login/request")
        #expect(bodyObject(of: try #require(rec.last)) == ["email": "a@b.c"])

        let verify = stubClient(body: #"{"session":"ok","hasPin":false}"#)
        #expect(try await verify.verifyLogin(code: "123456").session == .ok)

        let none = stubClient(body: #"{"error":"no_pending_login"}"#)
        await #expect(throws: APIError.rejected(code: "no_pending_login", message: nil)) { try await none.verifyLogin(code: "1") }
        let failed = stubClient(status: 502, body: #"{"error":"failed","message":"Wrong code"}"#)
        await #expect(throws: APIError.service(message: "Wrong code")) { try await failed.verifyLogin(code: "1") }
    }

    @Test func deviceRegistration() async throws {
        let rec = Recorder()
        let client = stubClient(body: #"{"ok":true,"push":true}"#, recorder: rec)
        try await client.registerDevice(token: "ab12", environment: "development", liveActivityStartToken: "cd34")
        #expect(bodyObject(of: try #require(rec.last)) == ["token": "ab12", "environment": "development", "liveActivityStartToken": "cd34"])
        try await client.registerDevice(token: "ab12", environment: "development")
        #expect(bodyObject(of: try #require(rec.last)) == ["token": "ab12", "environment": "development"])
        try await client.registerLiveActivity(token: "ef56", environment: "development", deviceToken: "ab12")
        #expect(bodyObject(of: try #require(rec.last)) == ["token": "ef56", "environment": "development", "deviceToken": "ab12"])
        #expect(rec.last?.url?.path == "/v1/live-activity")
        let bad = stubClient(body: #"{"error":"bad_token"}"#)
        await #expect(throws: APIError.rejected(code: "bad_token", message: nil)) { try await bad.registerDevice(token: "zz", environment: "development") }
    }

    @Test func errorsHavePlainWords() {
        #expect(APIError.notConfigured.errorDescription?.contains("Settings") == true)
        #expect(APIError.unauthorized.errorDescription?.contains("token") == true)
        #expect(APIError.service(message: "Boom").errorDescription == "Boom")
        #expect(APIError.rejected(code: "bad_pin", message: nil).errorDescription?.contains("6 digits") == true)
        #expect(Data([0xab, 0x01, 0xff]).hexString == "ab01ff")
    }
}
