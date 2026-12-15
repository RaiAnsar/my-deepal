import ActivityKit
import Foundation

/// The charging Live Activity. The service pushes exactly these content-state keys; do not rename them.
struct ChargingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var percent: Int
        /// "charging" | "complete" | "interrupted" | "scheduled" | "limit"
        var phase: String
        var minutesToFull: Int?
        /// Unix seconds when full is expected.
        var endsAt: Int?
        var currentA: Double?
        var rangeKm: Int?
        /// Unix seconds.
        var updatedAt: Int
    }

    var vehicleName: String
}

extension ChargingAttributes.ContentState {
    var isCharging: Bool { phase == "charging" }
    var endDate: Date? { endsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
}
