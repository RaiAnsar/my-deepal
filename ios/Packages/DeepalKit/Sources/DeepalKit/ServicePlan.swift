import Foundation

/// A personal odometer schedule. Intervals come from the owner’s service booklet.
public struct ServicePlan: Codable, Equatable, Sendable {
    public let due: Int
    public let interval: Int
    public let lead: Int
    public let completed: Int?

    public init?(due: Int, interval: Int, lead: Int, completed: Int? = nil) {
        guard (1...9_999_999).contains(due), (1...999_999).contains(interval),
              (0..<interval).contains(lead), completed.map({ $0 >= 0 && $0 < due }) ?? true else { return nil }
        self.due = due
        self.interval = interval
        self.lead = lead
        self.completed = completed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let value = try ServicePlan(due: c.decode(Int.self, forKey: .due),
                                          interval: c.decode(Int.self, forKey: .interval),
                                          lead: c.decode(Int.self, forKey: .lead),
                                          completed: c.decodeIfPresent(Int.self, forKey: .completed)) else {
            throw DecodingError.dataCorruptedError(forKey: .due, in: c, debugDescription: "Invalid service distances")
        }
        self = value
    }

    public func remaining(at km: Double?) -> Double? {
        guard let km, km.isFinite, km >= Double(completed ?? 0) else { return nil }
        return Double(due) - km
    }

    public func serviced(at km: Int) -> ServicePlan? {
        guard ((completed ?? 0)...9_999_999).contains(km) else { return nil }
        return ServicePlan(due: km + interval, interval: interval, lead: lead, completed: km)
    }
}
