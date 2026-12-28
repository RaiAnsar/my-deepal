import Foundation

enum WidgetReport {
    typealias Cache = ConfigStore.CachedState

    static func latest(_ first: Cache?, _ second: Cache?) -> Cache? {
        guard let first else { return second }
        guard let second else { return first }
        let a = first.state
        let b = second.state
        // An explicit sign-out takes precedence over an older successful response.
        if a.session == .ok && b.session == .ok {
            if (a.updatedAt ?? 0) != (b.updatedAt ?? 0) {
                return (a.updatedAt ?? 0) > (b.updatedAt ?? 0) ? first : second
            }
            if let x = a.polledAt, let y = b.polledAt, x != y { return x > y ? first : second }
        }
        return first.savedAt > second.savedAt ? first : second
    }

    static func refresh(cached: Cache?, now: Date, load: () async throws -> ServiceState) async -> Cache? {
        if let cached, cached.state.session == .ok, let date = cached.state.updatedDate,
           date <= now, now.timeIntervalSince(date) < 120,
           (0..<120).contains(now.timeIntervalSince(cached.savedAt)) { return cached }
        do {
            let state = try await load()
            guard state.session == .ok else { return Cache(state: ServiceState(), savedAt: now) }
            return Cache(state: state, savedAt: now)
        } catch APIError.unauthorized, APIError.http(status: 403) {
            return Cache(state: ServiceState(), savedAt: now)
        } catch {
            return cached
        }
    }
}
