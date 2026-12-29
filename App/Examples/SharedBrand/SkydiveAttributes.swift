import ActivityKit
import Foundation

struct SkydiveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: Phase = .ready
        var levels = [Int](repeating:0,count:5)
        var turns = 0
        var issue: ControlIssue?
        var title: String { issue?.title ?? phase.title }
        var sharingActive: Bool { phase.sharingActive }
        var feedbackNote: SessionNote? {
            if case .feedback(let note) = phase { return note }
            return nil
        }
    }

    enum Phase: Codable, Hashable {
        case ready, sharing, paused, feedback(SessionNote)

        var title: String {
            switch self {
            case .ready: String(localized:"Connecting")
            case .sharing: String(localized:"Listening")
            case .paused: String(localized:"Sharing paused")
            case .feedback(let note):
                switch note.kind {
                case .reply: String(localized:"Reply")
                case .done: String(localized:"Done")
                case .progress: String(localized:"Working")
                case .help: String(localized:"Needs help")
                }
            }
        }

        var sharingActive: Bool {
            switch self {
            case .sharing, .feedback: true
            default: false
            }
        }
    }
}

/// Keeps the pairing code in view while the user enters it in Settings.
struct PairingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var paired = false
    }
    let code: String
}
