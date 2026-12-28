import Foundation

/// Plain-English formatting for the screen, widgets and Siri. No locale surprises: always English.
public enum Format {
    private static func whole(_ v: Double) -> Int { Int(v.rounded()) }

    /// 221 -> "3 h 41 min", 45 -> "45 min", 120 -> "2 h".
    public static func duration(minutes: Int) -> String {
        let m = max(minutes, 0)
        let h = m / 60, rest = m % 60
        if h == 0 { return "\(rest) min" }
        if rest == 0 { return "\(h) h" }
        return "\(h) h \(rest) min"
    }

    /// 221 -> "3 hours 41 minutes", for speech.
    public static func spokenDuration(minutes: Int) -> String {
        let m = max(minutes, 0)
        let h = m / 60, rest = m % 60
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if h == 0 { return unit(rest, "minute") }
        if rest == 0 { return unit(h, "hour") }
        return "\(unit(h, "hour")) \(unit(rest, "minute"))"
    }

    public static func km(_ value: Double) -> String { "\(whole(value)) km" }

    public static func percent(_ value: Double) -> String { "\(whole(value))%" }

    public static func degrees(_ value: Double) -> String { "\(whole(value))°" }

    /// The service reports tire pressure in bar; the app shows and compares whole PSI.
    public static let psiPerBar = 14.5038
    public static func psiValue(bar: Double) -> Int { Int((bar * psiPerBar).rounded()) }
    public static func psi(bar: Double) -> String { "\(psiValue(bar: bar)) psi" }
    public static func bar(psi: Int) -> Double { Double(psi) / psiPerBar }

    public static func amps(_ value: Double) -> String { String(format: "%.1f A", value) }

    /// "111 km electric + 598 km fuel"; with only one part known, just that part.
    public static func rangeSplit(electricKm: Double?, fuelKm: Double?) -> String? {
        switch (electricKm, fuelKm) {
        case let (e?, f?): return "\(km(e)) electric + \(km(f)) fuel"
        case let (e?, nil): return "\(km(e)) electric"
        case let (nil, f?): return "\(km(f)) fuel"
        case (nil, nil): return nil
        }
    }

    /// "2 min ago". Under 45 s is "just now".
    public static func ago(from date: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 45 { return "just now" }
        if s < 90 { return "1 min ago" }
        let minutes = (s + 30) / 60
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = (minutes + 30) / 60
        if hours < 24 { return "\(hours) h ago" }
        return "\((hours + 12) / 24) d ago"
    }

    /// "updated 2 min ago", or "updated just now". nil -> "not read yet".
    public static func updatedAgo(_ timestamp: Int?, now: Date = Date()) -> String {
        guard let timestamp else { return "not read yet" }
        let text = ago(from: Date(timeIntervalSince1970: TimeInterval(timestamp)), now: now)
        return "updated \(text)"
    }

    /// Older than this and the numbers should be flagged as stale. The service reads at least every 15 minutes.
    public static let clockSkew: TimeInterval = 120
    public static let staleAfter: TimeInterval = 30 * 60

    public static func isStale(_ timestamp: Int?, now: Date = Date()) -> Bool {
        guard let timestamp else { return false }
        return now.timeIntervalSince(Date(timeIntervalSince1970: TimeInterval(timestamp))) > staleAfter
    }

    /// The clock time the battery is expected to be full, "22:10".
    public static func fullAt(minutes: Int, now: Date = Date(), calendar: Calendar = .current) -> String {
        let date = now.addingTimeInterval(TimeInterval(minutes * 60))
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    public static func chargeStateWords(_ state: ServiceState.Battery?) -> String {
        guard let b = state else { return "Unknown" }
        switch b.chargeState {
        case .chargingAC: return "Charging on AC"
        case .chargingDC: return "Fast charging on DC"
        case .scheduled: return "Waiting for scheduled charging"
        case .plugged: return (b.percent ?? 0) >= 100 ? "Fully charged" : "Plugged in, not charging"
        case .unplugged: return "Not plugged in"
        case .unknown, .none:
            if b.charging == true { return "Charging" }
            if b.plugged == true { return "Plugged in" }
            if b.plugged == false { return "Not plugged in" }
            return "Unknown"
        }
    }
}

/// Spoken answers for Siri.
public enum Spoken {
    /// "68 percent, 114 kilometres electric and 598 on fuel. About 3 hours 41 minutes to full."
    public static func battery(_ s: ServiceState) -> String {
        guard let b = s.battery, let percent = b.percent else { return "I don't have a battery reading yet." }
        var text = "\(Int(percent.rounded())) percent"
        let electric = b.rangeKm.map { Int($0.rounded()) }
        let fuel = s.fuel?.rangeKm.map { Int($0.rounded()) }
        switch (electric, fuel) {
        case let (e?, f?): text += ", \(e) kilometres electric and \(f) on fuel"
        case let (e?, nil): text += ", \(e) kilometres electric"
        case let (nil, f?): text += ", \(f) kilometres on fuel"
        case (nil, nil): break
        }
        text += "."
        if s.isCharging, let m = b.minutesToFull {
            text += " About \(Format.spokenDuration(minutes: m)) to full."
        } else if s.isCharging {
            text += " It is charging."
        }
        return text
    }

    public static func locked(_ s: ServiceState) -> String {
        switch s.locked {
        case true?: "Yes, the car is locked."
        case false?: "No, the car is unlocked."
        case nil: "I don't know yet. The car has not reported its locks."
        }
    }
}
