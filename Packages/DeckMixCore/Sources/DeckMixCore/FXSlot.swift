import Foundation

/// Beat length and feedback for one effect. A new `EffectKind` case supplies its own defaults.
public struct EffectParameters: Equatable, Sendable {
    public var division: BeatFraction
    public var feedback: Double

    public init(division: BeatFraction, feedback: Double) {
        self.division = division
        self.feedback = feedback
    }
}

/// An effect a send slot can run.
///
/// Adding one is a new case, plus `title`, `detail`, and `defaults`. The FX
/// page lists every case. The engine then needs a tone for that case.
public enum EffectKind: String, CaseIterable, Hashable, Sendable {
    case echo
    case delay

    public var title: String {
        switch self {
        case .echo: return "Echo"
        case .delay: return "Delay"
        }
    }

    public var detail: String {
        switch self {
        case .echo: return "Damped repeats"
        case .delay: return "Clean repeats"
        }
    }

    public var defaults: EffectParameters {
        switch self {
        case .echo: return EffectParameters(division: .half, feedback: 0.7)
        case .delay: return EffectParameters(division: .quarter, feedback: 0.35)
        }
    }
}

public enum FXSlotID: String, CaseIterable, Hashable, Sendable {
    case fx1
    case fx2
    case fx3
    case fx4

    public var title: String {
        switch self {
        case .fx1: return "FX1"
        case .fx2: return "FX2"
        case .fx3: return "FX3"
        case .fx4: return "FX4"
        }
    }
}

/// Which effect, if any, is loaded on each send. A slot holds one effect.
public struct FXAssignment: Equatable, Sendable {
    public var fx1: EffectKind?
    public var fx2: EffectKind?
    public var fx3: EffectKind?
    public var fx4: EffectKind?

    public init(fx1: EffectKind?, fx2: EffectKind?, fx3: EffectKind? = nil, fx4: EffectKind? = nil) {
        self.fx1 = fx1
        self.fx2 = fx2
        self.fx3 = fx3
        self.fx4 = fx4
    }

    /// Echo on FX1, delay on FX2. FX3 and FX4 start empty.
    public static let standard = FXAssignment(fx1: .echo, fx2: .delay)

    public func kind(on slot: FXSlotID) -> EffectKind? {
        switch slot {
        case .fx1: return fx1
        case .fx2: return fx2
        case .fx3: return fx3
        case .fx4: return fx4
        }
    }

    public func slot(of effect: EffectKind) -> FXSlotID? {
        FXSlotID.allCases.first { self.kind(on: $0) == effect }
    }

    /// Put `kind` on `slot`, or on neither when `slot` is nil.
    /// The effect leaves its old slot. Whatever was on the new slot is replaced.
    public func assigning(_ kind: EffectKind, to slot: FXSlotID?) -> FXAssignment {
        var next = self
        for id in FXSlotID.allCases where next.kind(on: id) == kind {
            next.set(nil, on: id)
        }
        if let slot {
            next.set(kind, on: slot)
        }
        return next
    }

    private mutating func set(_ kind: EffectKind?, on slot: FXSlotID) {
        switch slot {
        case .fx1: fx1 = kind
        case .fx2: fx2 = kind
        case .fx3: fx3 = kind
        case .fx4: fx4 = kind
        }
    }
}

/// UserDefaults values for the four slots. A missing FX1 or FX2 key is the
/// factory effect. A missing FX3 or FX4 key is empty. `"none"` is an empty
/// slot. An unknown name is empty too. The same effect is kept on the
/// earliest slot only.
public enum FXMapping {
    public static let none = "none"

    public static func assignment(
        fx1 raw1: String?,
        fx2 raw2: String?,
        fx3 raw3: String? = nil,
        fx4 raw4: String? = nil
    ) -> FXAssignment {
        var chosen: [EffectKind?] = [
            decode(raw1, fallback: .echo),
            decode(raw2, fallback: .delay),
            decode(raw3, fallback: nil),
            decode(raw4, fallback: nil),
        ]
        var seen = Set<EffectKind>()
        for index in chosen.indices {
            guard let kind = chosen[index] else { continue }
            if seen.contains(kind) {
                chosen[index] = nil
            } else {
                seen.insert(kind)
            }
        }
        return FXAssignment(fx1: chosen[0], fx2: chosen[1], fx3: chosen[2], fx4: chosen[3])
    }

    public static func store(_ kind: EffectKind?) -> String {
        kind?.rawValue ?? none
    }

    private static func decode(_ raw: String?, fallback: EffectKind?) -> EffectKind? {
        guard let raw else { return fallback }
        if raw == none { return nil }
        return EffectKind(rawValue: raw)
    }
}
