import Foundation

/// An effect a send slot can run. Add a case here, then teach the engine how
/// that case sounds. The slot's beat length and feedback stay with the slot.
public enum EffectKind: String, CaseIterable, Equatable, Sendable {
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

    public var defaultKind: EffectKind {
        switch self {
        case .fx1: return .echo
        case .fx2: return .delay
        }
    }
}

/// Which effect a slot runs. An unknown or missing stored value uses the default.
public enum FXMapping {
    public static func kind(stored raw: String?, for slot: FXSlotID) -> EffectKind {
        guard let raw, let kind = EffectKind(rawValue: raw) else { return slot.defaultKind }
        return kind
    }
}
