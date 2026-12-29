import AVFAudio
import CarPlay
import UIKit

/// The lists behind the voice screen's top buttons.
@MainActor final class CarPlayPages {
    enum Page { case replies, ideas, status }

    /// Everything a list shows. A change here redraws it.
    private struct Snapshot: Equatable {
        var replies: [UUID]
        var unreadable: Bool
        var reading: UUID?
        var active: Bool
        var streaming: Bool
        var usage: Bool
        var loading: Bool
    }

    @Observable final class Limits {
        var usage: AccountUsage?
        var loading = false
    }

    private let scale: CGFloat
    private let close: () -> Void
    private let limits = Limits()
    private var updates: Task<Void,Never>?
    private var loading: Task<Void,Never>?
    private var session: SkydiveSession { .shared }

    init(scale: CGFloat, close: @escaping () -> Void) {
        self.scale = scale
        self.close = close
    }

    func open(_ page: Page) -> CPListTemplate {
        let title: String
        switch page {
        case .replies: title = String(localized:"Replies"); ReplyInbox.shared.load()
        case .ideas: title = String(localized:"Try saying")
        case .status: title = String(localized:"Status"); loadUsage()
        }
        let list = CPListTemplate(title:title,sections:sections(page))
        if page == .replies {
            list.emptyViewTitleVariants = [String(localized:"No replies yet")]
            list.emptyViewSubtitleVariants = [ReplyInbox.shared.storageError
                ? String(localized:"Couldn’t access saved replies. Unlock this iPhone and try again.")
                : String(localized:"Ask Skydive a question during a session. You can listen to the answers here.")]
        }
        updates?.cancel()
        updates = Task { [weak self, weak list] in
            var last = self?.snapshot
            for await _ in Observations({ [weak self] in self?.snapshot }) {
                guard let self, let list, !Task.isCancelled else { return }
                let next = self.snapshot
                guard next != last else { continue }
                last = next
                list.updateSections(self.sections(page))
            }
        }
        return list
    }

    func closed() {
        updates?.cancel(); updates = nil
        loading?.cancel(); loading = nil
    }

    private var snapshot: Snapshot {
        let inbox = ReplyInbox.shared
        return Snapshot(replies:inbox.items.map(\.id),unreadable:inbox.storageError,reading:ReplyReader.shared.reading,
                        active:session.live.active,streaming:session.live.streaming,
                        usage:limits.usage != nil,loading:limits.loading)
    }

    private func sections(_ page: Page) -> [CPListSection] {
        switch page {
        case .replies: replies()
        case .ideas: ideas()
        case .status: status()
        }
    }

    // MARK: Replies

    /// "Today at 9:58 PM". Several replies can share an hour, so show the minute.
    private static let time: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .medium
        format.timeStyle = .short
        format.doesRelativeDateFormatting = true
        return format
    }()

    /// Times only. The text is for listening, not for reading at the wheel.
    private func replies() -> [CPListSection] {
        let items = ReplyInbox.shared.items.prefix(min(12,CPListTemplate.maximumItemCount)).map { reply in
            let reading = ReplyReader.shared.reading == reply.id
            let title = Self.time.string(from:reply.date)
            let detail = reading ? String(localized:"Tap to stop")
                : session.live.streaming ? String(localized:"Tap to listen. Skydive pauses while it reads.")
                : String(localized:"Tap to listen")
            return item(title,detail,reading ? "stop.fill" : "speaker.wave.2.fill",reading ? .systemRed : .systemBlue) {
                SkydiveSession.shared.readAloud(reply)
            }
        }
        return items.isEmpty ? [] : [CPListSection(items:items)]
    }

    // MARK: Ideas

    private func ideas() -> [CPListSection] {
        let lines: [(String,String,UIColor)] = [
            (String(localized:"“Navigate to the nearest gas station”"),"location.fill",.systemGreen),
            (String(localized:"“Play some relaxing music”"),"music.note",.systemPink),
            (String(localized:"“Skip this song”"),"forward.fill",.systemOrange),
            (String(localized:"“Open Maps and show the whole route”"),"map.fill",.systemBlue),
            (String(localized:"“Take a screenshot”"),"camera.fill",.systemPurple)
        ]
        let detail = session.live.active ? nil : String(localized:"Tap to start, then say it")
        return [CPListSection(items:lines.map { text, symbol, color in
            item(text,detail,symbol,color) { [weak self] in
                self?.close()
                SkydiveSession.shared.startFromCar()
            }
        })]
    }

    // MARK: Status

    private func status() -> [CPListSection] {
        let signedIn = session.account.signedIn
        let paired = UserDefaults.standard.bool(forKey:"glide.connectedOnce")
        let mic = AVAudioApplication.shared.recordPermission == .granted
        let approval = ActionApproval.current
        let onPhone = String(localized:"Finish this in Skydive on your iPhone")
        let setup = [
            item("ChatGPT",signedIn ? String(localized:"Connected") : onPhone,"person.fill",signedIn ? .systemGreen : .systemOrange),
            item(String(localized:"Phone control"),paired ? String(localized:"Set up") : onPhone,"iphone",paired ? .systemGreen : .systemOrange),
            item(String(localized:"Microphone"),mic ? String(localized:"Allowed") : onPhone,"mic.fill",mic ? .systemGreen : .systemOrange),
            item(String(localized:"Approving actions"),approval == .full ? String(localized:"Full access") : (approval == .confirm ? "逐次确认" : String(localized:"Approve for me")),"checkmark.shield.fill",approval == .full ? .systemOrange : .systemBlue)
        ]
        var usage: [CPListItem] = []
        if let windows = limits.usage?.windows {
            usage = windows.map { window in
                let reset = Date(timeIntervalSince1970:Double(window.reset_at)).formatted(.relative(presentation:.named))
                let low = window.used_percent >= 80
                return item(String(localized:"\(window.label) · \(window.remaining) left"),String(localized:"Resets \(reset)"),
                            "gauge.with.dots.needle.50percent",low ? .systemOrange : .systemTeal)
            }
        } else {
            usage = [item(limits.loading ? String(localized:"Checking…") : String(localized:"Account limits unavailable"),
                          limits.loading ? nil : String(localized:"Tap to try again"),"arrow.clockwise",.systemGray) { [weak self] in self?.loadUsage() }]
        }
        return [CPListSection(items:usage,header:String(localized:"Account usage"),sectionIndexTitle:nil),
                CPListSection(items:setup,header:String(localized:"Setup"),sectionIndexTitle:nil)]
    }

    private func loadUsage() {
        guard !limits.loading else { return }
        limits.loading = true
        session.account.restoreIfNeeded()
        loading = Task { [limits] in
            let usage = await SkydiveSession.shared.account.usage()
            if let usage { limits.usage = usage }
            limits.loading = false
        }
    }

    // MARK: Rows

    private func item(_ text: String, _ detail: String?, _ symbol: String, _ color: UIColor, action: (@MainActor () -> Void)? = nil) -> CPListItem {
        let side = min(CPListItem.maximumImageSize.width,CPListItem.maximumImageSize.height)
        let row = CPListItem(text:text,detailText:detail,image:CarPlayArt.icon(symbol,color,side:side,scale:scale))
        // CarPlay may call this off the main thread, like its buttons.
        let run = action
        row.handler = { @Sendable _, done in
            done()
            if let run { Task { @MainActor in run() } }
        }
        return row
    }
}
