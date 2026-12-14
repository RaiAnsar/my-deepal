import Foundation

/// Service address, token and the last state, kept in the app group's defaults so the app, the widgets and the
/// Siri intents all see the same thing. Build values come from Info.plist; the owner can override them in Settings.
public struct ConfigStore: Sendable {
    public let suiteName: String?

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
        static let cachedState = "state.cached.json"
        static let cachedAt = "state.cached.at"
        static let presets = "presets.cached"
    }

    // MARK: Service address

    /// Copy the values compiled into Info.plist. Called on every launch; it never touches the owner's overrides.
    public func saveBuildValues(url: String?, token: String?) {
        let d = defaults
        d.set(Self.clean(url), forKey: Key.buildURL)
        d.set(Self.clean(token), forKey: Key.buildToken)
    }

    public var buildURL: String { defaults.string(forKey: Key.buildURL) ?? "" }
    public var buildToken: String { defaults.string(forKey: Key.buildToken) ?? "" }

    public var overrideURL: String {
        get { defaults.string(forKey: Key.overrideURL) ?? "" }
        nonmutating set { defaults.set(Self.clean(newValue), forKey: Key.overrideURL) }
    }

    public var overrideToken: String {
        get { defaults.string(forKey: Key.overrideToken) ?? "" }
        nonmutating set { defaults.set(Self.clean(newValue), forKey: Key.overrideToken) }
    }

    public var effectiveURLString: String { overrideURL.isEmpty ? buildURL : overrideURL }
    public var effectiveToken: String { overrideToken.isEmpty ? buildToken : overrideToken }

    /// nil until both an address and a token exist.
    public var config: ServiceConfig? {
        guard let url = Self.url(from: effectiveURLString), !effectiveToken.isEmpty else { return nil }
        return ServiceConfig(baseURL: url, token: effectiveToken)
    }

    public func clearOverrides() {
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

    public struct CachedState: Sendable {
        public var state: ServiceState
        public var savedAt: Date
    }

    public func saveState(json: Data, at date: Date = Date()) {
        let d = defaults
        d.set(json, forKey: Key.cachedState)
        d.set(date.timeIntervalSince1970, forKey: Key.cachedAt)
    }

    public func cachedState() -> CachedState? {
        let d = defaults
        guard let data = d.data(forKey: Key.cachedState), let state = try? JSONDecoder().decode(ServiceState.self, from: data) else { return nil }
        let at = d.double(forKey: Key.cachedAt)
        return CachedState(state: state, savedAt: Date(timeIntervalSince1970: at))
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
        if let data = try? JSONEncoder().encode(p) { defaults.set(data, forKey: Key.presets) }
    }

    public func presets() -> Presets {
        guard let data = defaults.data(forKey: Key.presets), let p = try? JSONDecoder().decode(Presets.self, from: data) else { return .fallback }
        return p
    }
}
