import Foundation
import Security

/// Service address, token and the last state, kept in the app group's defaults so the app, the widgets and the
/// Siri intents all see the same thing. Build values come from Info.plist; the owner can override them in Settings.
public struct ConfigStore: Sendable {
    public let suiteName: String?

    public static var isCommunity: Bool {
        Bundle.main.object(forInfoDictionaryKey: "HostedService") as? String == "YES"
    }

    // Only a random installation marker goes in shared defaults. On reinstall the
    // marker is absent, so even an old device Keychain item cannot revive a login.
    private static let marker = "community.installation"
    private var keychain: [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "MyDeepal.community"]
        if let suiteName { query[kSecAttrAccessGroup as String] = suiteName }
        return query
    }

    public func storeAccess(_ access: String, localScope: String) throws {
        guard Self.isCommunity, localScope.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              access.range(of: #"^[0-9a-f]{64}\.[0-9a-f]{64}$"#, options: .regularExpression) != nil
        else { throw APIError.decoding }
        let marker = UUID().uuidString
        var item = keychain
        item[kSecAttrAccount as String] = marker
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecValueData as String] = Data((localScope + access).utf8)
        clearAccess()
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw APIError.service(message: "Couldn’t save your sign-in in Keychain.")
        }
        defaults.set(marker, forKey: Self.marker)
    }

    public func clearAccess() {
        guard Self.isCommunity else { return }
        for key in [Key.cachedState, Key.cachedAt, Key.widgetReport, Key.presets] { defaults.removeObject(forKey: scoped(key)) }
        defaults.removeObject(forKey: Self.marker)
        SecItemDelete(keychain as CFDictionary)
    }

    private var access: String? {
        guard let marker = defaults.string(forKey: Self.marker) else { return nil }
        var item = keychain
        item[kSecAttrAccount as String] = marker
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func scoped(_ key: String) -> String {
        guard Self.isCommunity else { return key }
        return "hosted." + (defaults.string(forKey: Self.marker) ?? "none") + "." + key
    }

    public init(suiteName: String?) {
        self.suiteName = suiteName
    }

    /// The store for this process: the app group named in Info.plist ("AppGroupID"), or standard defaults without one.
    public static var shared: ConfigStore {
        ConfigStore(suiteName: Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String)
    }

    private var defaults: UserDefaults {
        if let suiteName, let d = UserDefaults(suiteName: suiteName) { return d }
        return .standard
    }

    private enum Key {
        static let buildURL = "service.url.build"
        static let buildToken = "service.token.build"
        static let overrideURL = "service.url.override"
        static let overrideToken = "service.token.override"
        static let widgetReport = "widget.report"
        static let cachedState = "state.cached.json"
        static let cachedAt = "state.cached.at"
        static let presets = "presets.cached"
    }

    // MARK: Service address

    /// Copy the values compiled into Info.plist. Called on every launch; it never touches the owner's overrides.
    public func saveBuildValues(url: String?, token: String?) {
        let previous = config
        defer { invalidateOldReports(previous) }
        let d = defaults
        d.set(Self.clean(url), forKey: Key.buildURL)
        d.set(Self.clean(token), forKey: Key.buildToken)
    }

    public var buildURL: String { defaults.string(forKey: Key.buildURL) ?? "" }
    public var buildToken: String { defaults.string(forKey: Key.buildToken) ?? "" }

    public var overrideURL: String {
        get { defaults.string(forKey: Key.overrideURL) ?? "" }
        nonmutating set {
            let previous = config
            defaults.set(Self.clean(newValue), forKey: Key.overrideURL)
            invalidateOldReports(previous)
        }
    }

    public var overrideToken: String {
        get { defaults.string(forKey: Key.overrideToken) ?? "" }
        nonmutating set {
            let previous = config
            defaults.set(Self.clean(newValue), forKey: Key.overrideToken)
            invalidateOldReports(previous)
        }
    }

    public var effectiveURLString: String { overrideURL.isEmpty ? buildURL : overrideURL }
    public var effectiveToken: String { overrideToken.isEmpty ? buildToken : overrideToken }

    /// nil until both an address and a token exist.
    public var config: ServiceConfig? {
        if Self.isCommunity {
            guard let access, access.count == 193 else { return nil }
            var result = ServiceConfig(baseURL: ServiceConfig.communityURL, token: String(access.dropFirst(64)))
            result.localScope = String(access.prefix(64))
            return result
        }
        guard let url = Self.url(from: effectiveURLString), !effectiveToken.isEmpty else { return nil }
        return ServiceConfig(baseURL: url, token: effectiveToken)
    }

    private func invalidateOldReports(_ previous: ServiceConfig?) {
        guard !Self.isCommunity, previous != config else { return }
        for key in [Key.cachedState, Key.cachedAt, Key.widgetReport] {
            defaults.removeObject(forKey: key)
        }
    }

    public func clearOverrides() {
        let previous = config
        defer { invalidateOldReports(previous) }
        defaults.removeObject(forKey: Key.overrideURL)
        defaults.removeObject(forKey: Key.overrideToken)
    }

    /// Accepts "host", "https://host" or "https://host/"; rejects anything without a host.
    public static func url(from string: String) -> URL? {
        var s = clean(string)
        guard !s.isEmpty, !s.contains("$(") else { return nil }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    private static func clean(_ s: String?) -> String {
        guard let s else { return "" }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // An unexpanded build variable means the value was never set.
        return trimmed.hasPrefix("$(") ? "" : trimmed
    }

    // MARK: Cached state (for the widget, the intents and a fast first paint)

    public struct CachedState: Sendable, Codable {
        public var state: ServiceState
        public var savedAt: Date
    }

    public func saveState(json: Data, at date: Date = Date()) {
        let d = defaults
        d.set(json, forKey: scoped(Key.cachedState))
        d.set(date.timeIntervalSince1970, forKey: scoped(Key.cachedAt))
    }

    public func cachedState() -> CachedState? {
        let d = defaults
        if Self.isCommunity && config == nil { return nil }
        guard let data = d.data(forKey: scoped(Key.cachedState)), let state = try? JSONDecoder().decode(ServiceState.self, from: data) else { return nil }
        let at = d.double(forKey: scoped(Key.cachedAt))
        return CachedState(state: state, savedAt: Date(timeIntervalSince1970: at))
    }

    // Keep extension reads out of the app's state and history. The installation marker
    // changes on sign-in. Capture the destination before awaiting any network work.
    private var widgetKey: String { scoped(Key.widgetReport) }

    public func widgetSnapshot() -> CachedState? {
        guard let config else { return nil }
        let result = widgetCache(key: widgetKey)
        return self.config == config ? result : nil
    }

    private func widgetCache(key: String) -> CachedState? {
        let data = defaults.data(forKey: key)
        let widget = data.flatMap { try? JSONDecoder().decode(CachedState.self, from: $0) }
        return WidgetReport.latest(cachedState(), widget)
    }

    public func refreshWidget() async -> CachedState? {
        let key = widgetKey
        guard let config, key == widgetKey else { return nil }
        let cached = widgetCache(key: key)
        let result = await WidgetReport.refresh(cached: cached, now: Date()) {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            return try await APIClient(config: config, session: session).widgetState()
        }
        guard self.config == config, key == widgetKey else { return nil }
        let latest = WidgetReport.latest(widgetCache(key: key), result)
        if let latest, let data = try? JSONEncoder().encode(latest) {
            defaults.set(data, forKey: key)
        }
        guard self.config == config, key == widgetKey else { return nil }
        return latest?.state.session == .ok ? latest : nil
    }

    // MARK: Presets (so a Siri request does not need a settings round trip)

    public struct Presets: Codable, Sendable, Equatable {
        public var heatC: Int
        public var coolC: Int
        public var climateMinutes: Int

        public init(heatC: Int, coolC: Int, climateMinutes: Int) {
            self.heatC = heatC
            self.coolC = coolC
            self.climateMinutes = climateMinutes
        }

        public static let fallback = Presets(heatC: 26, coolC: 20, climateMinutes: 30)
    }

    public func savePresets(from settings: ServiceSettings) {
        let p = Presets(heatC: settings.heatC, coolC: settings.coolC, climateMinutes: settings.climateMinutes)
        if let data = try? JSONEncoder().encode(p) { defaults.set(data, forKey: scoped(Key.presets)) }
    }

    public func presets() -> Presets {
        guard let data = defaults.data(forKey: scoped(Key.presets)), let p = try? JSONDecoder().decode(Presets.self, from: data) else { return .fallback }
        return p
    }
}
