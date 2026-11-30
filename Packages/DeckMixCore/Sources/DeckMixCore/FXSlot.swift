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

public enum FXSlotID: String, CaseIterable, Equatable, Sendable {
    case fx1
    case fx2

    public var title: String {
        switch self {
        case .fx1: return "FX1"
        case .fx2: return "FX2"
        }
    }
}

/// Which effect, if any, is loaded on each send. A slot holds one effect.
public struct FXAssignment: Equatable, Sendable {
    public var fx1: EffectKind?
    public var fx2: EffectKind?

    public init(fx1: EffectKind?, fx2: EffectKind?) {
        self.fx1 = fx1
        self.fx2 = fx2
    }

    public static let standard = FXAssignment(fx1: .echo, fx2: .delay)

    public func kind(on slot: FXSlotID) -> EffectKind? {
        switch slot {
        case .fx1: return fx1
        case .fx2: return fx2
        }
    }

    public func slot(of kind: EffectKind) -> FXSlotID? {
        if fx1 == kind { return .fx1 }
        if fx2 == kind { return .fx2 }
        return nil
    }

    /// Put `kind` on `slot`, or on neither when `slot` is nil.
    /// The effect leaves its old slot. Whatever was on the new slot is replaced.
    public func assigning(_ kind: EffectKind, to slot: FXSlotID?) -> FXAssignment {
        var next = self
        if next.fx1 == kind { next.fx1 = nil }
        if next.fx2 == kind { next.fx2 = nil }
        switch slot {
        case .fx1: next.fx1 = kind
        case .fx2: next.fx2 = kind
        case nil: break
        }
        return next
    }
}

/// UserDefaults values for the two slots. A missing key is the factory assignment.
/// `"none"` is an empty slot. An unknown name is empty too.
public enum FXMapping {
    public static let none = "none"

    public static func assignment(fx1 raw1: String?, fx2 raw2: String?) -> FXAssignment {
        let first = decode(raw1, fallback: .echo)
        var second = decode(raw2, fallback: .delay)
        if let first, second == first {
            second = nil
        }
        return FXAssignment(fx1: first, fx2: second)
    }

    public static func store(_ kind: EffectKind?) -> String {
        kind?.rawValue ?? none
    }

    private static func decode(_ raw: String?, fallback: EffectKind) -> EffectKind? {
        guard let raw else { return fallback }
        if raw == none { return nil }
        return EffectKind(rawValue: raw)
    }
}
