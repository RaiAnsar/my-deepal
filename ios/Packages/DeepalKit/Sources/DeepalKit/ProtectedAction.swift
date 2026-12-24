import Foundation
import Security

/// These wire values are signed. Never derive an action from a fresh reading after consent.
public enum ProtectedAction: String, Sendable, Identifiable, CaseIterable {
    case lock, unlock, openWindows, closeWindows, openTrunk, closeTrunk, setup
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .lock: "Lock doors"
        case .unlock: "Unlock doors"
        case .openWindows: "Open all windows"
        case .closeWindows: "Close all windows"
        case .openTrunk: "Open trunk"
        case .closeTrunk: "Close trunk"
        case .setup: "Set up vehicle controls"
        }
    }

    public var command: Command? {
        switch self {
        case .lock, .unlock: .lock(locked: self == .lock)
        case .openWindows, .closeWindows: .windows(open: self == .openWindows)
        case .openTrunk, .closeTrunk: .trunk(open: self == .openTrunk)
        case .setup: nil
        }
    }

    public struct Observation: Equatable, Sendable {
        public let matches: Bool
        public let message: String
        public let at: Date
    }

    /// A command acknowledgment alone says nothing about the final position.
    /// The Worker only tags a new, timestamped report after dispatch.
    public func observation(in state: ServiceState?, requestId: String?) -> Observation? {
        guard self != .setup, let requestId, !requestId.isEmpty,
              let state, state.session == .ok, let report = state.accessReport,
              report.id == requestId, report.action == rawValue, report.at == state.accessReportedAt,
              let updatedAt = state.updatedAt, report.at <= updatedAt else { return nil }
        let at = Date(timeIntervalSince1970: TimeInterval(report.at))
        switch self {
        case .lock, .unlock:
            guard let locked = state.locked else { return nil }
            return Observation(matches: locked == (self == .lock),
                               message: locked ? "Doors reported locked." : "Doors reported unlocked.", at: at)
        case .openTrunk, .closeTrunk:
            guard let open = state.openings?.trunk else { return nil }
            return Observation(matches: open == (self == .openTrunk),
                               message: open ? "Trunk reported open." : "Trunk reported closed.", at: at)
        case .openWindows, .closeWindows:
            guard state.openings?.windowsUncertain == false, let w = state.openings?.windows else { return nil }
            let positions = [w.frontLeft, w.frontRight, w.rearLeft, w.rearRight].compactMap { $0 }
            guard positions.count == 4 else { return nil }
            let count = positions.filter { $0 }.count
            let message = switch count {
            case 0: "All four windows reported closed."
            case 4: "All four windows reported open."
            default: "\(count) of 4 windows reported open."
            }
            return Observation(matches: count == (self == .openWindows ? 4 : 0), message: message, at: at)
        case .setup: return nil
        }
    }

    public func input(challenge: String, publicKey: String, safeCode: String) -> Data {
        Data(["mydeepal/control/v1", challenge, rawValue, publicKey, safeCode].joined(separator: "\n").utf8)
    }

    /// Changan's existing request key, PKCS#1 representation of the SPKI in service/src/deepal/crypto.js.
    /// Only the randomized ciphertext goes to the relay.
    public static func encrypt(_ pin: String) throws -> String {
        guard pin.utf8.count == 6, pin.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw APIError.rejected(code: "bad_pin", message: nil)
        }
        let attrs = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeyClass as String: kSecAttrKeyClassPublic] as CFDictionary
        guard let data = Data(base64Encoded: "MIIBCgKCAQEAkyhr43cBPTJ3jLiYsmbUwUp74cMJIOju5vqVzgtuK63Q99qV6iVT8wN5cXlyMtWI2mfOmhIao/fUN821im69MfOHsWXdqQEo5e9v654GPw+bju0pCphEPtD1I0VcyS34QkAu04urSun2U1q3Dr2OICLVWSnLa+01ioKxkaB0D209zXcls2eFQpvRAWm7xxVsoqzSwqp+neu5quOpn+eO/bW0TxcSQ8VZcDEUvadRTLSR0eOWgRuHIBiD2RGqPIPzKCm5A14q1qhxUZ8U0pmYe0Sx7eMy4RVe2iW7fnjc6pxTUMBkercSL26mevYouuCKqyie+LVQAtGa29RMl/lyiwIDAQAB"),
              let key = SecKeyCreateWithData(data as CFData, attrs, nil),
              let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, Data(pin.utf8) as CFData, nil) else {
            throw APIError.service(message: "Couldn’t protect your PIN.")
        }
        return (cipher as Data).base64EncodedString()
    }
}

public extension Command {
    var protectedAction: ProtectedAction? {
        switch self {
        case let .lock(v): v ? .lock : .unlock
        case let .windows(v): v ? .openWindows : .closeWindows
        case let .trunk(v): v ? .openTrunk : .closeTrunk
        default: nil
        }
    }
}
