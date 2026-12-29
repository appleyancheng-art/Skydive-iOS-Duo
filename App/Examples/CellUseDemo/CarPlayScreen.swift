import Foundation

/// What Skydive's CarPlay screen shows. Titles stay short and never include a
/// reply: those belong on the iPhone, not in front of someone who is driving.
struct CarPlayScreen: Equatable {
    enum Stage: String, CaseIterable { case ready, connecting, listening, working, attention }
    enum Action: Equatable { case start, stop, pause, resume }

    /// Values copied from the session, so the rules can be tested alone.
    struct Status: Equatable {
        var starting = false
        /// What the user has to do before a start can go on.
        var wait = ""
        var active = false
        var connected = false
        var paused = false
        var audioReady = false
        var issue: ControlIssue?
        var note: SessionNote.Kind?
        var problem = ""
    }

    let stage: Stage
    /// Only for attention. The other stages have fixed titles.
    var detail = ""
    /// The user or a call paused the session, which isn't a problem to fix.
    var paused = false
    let actions: [Action]

    init(_ status: Status) {
        if status.starting && !status.wait.isEmpty {
            stage = .attention; detail = status.wait; actions = [.stop]
        } else if status.starting || (status.active && !status.connected) {
            stage = .connecting; actions = [.stop]
        } else if !status.active {
            stage = status.problem.isEmpty ? .ready : .attention
            detail = status.problem
            actions = [.start]
        } else if status.paused {
            stage = .attention; paused = true
            detail = status.issue?.title ?? String(localized:"Paused")
            actions = [.resume,.stop]
        } else if let issue = status.issue {
            stage = .attention; detail = issue.title; actions = [.stop]
        } else if !status.audioReady {
            stage = .connecting; actions = [.stop]
        } else if status.note == .help {
            stage = .attention; detail = String(localized:"Needs help"); actions = [.stop]
        } else {
            stage = status.note == .progress ? .working : .listening
            actions = Self.actions(for:stage)
        }
    }

    /// Buttons for the fixed stages, which CarPlay needs before they are shown.
    static func actions(for stage: Stage) -> [Action] {
        switch stage {
        case .ready: [.start]
        case .connecting, .attention: [.stop]
        case .listening, .working: [.pause,.stop]
        }
    }
}
