import CarPlay
import UIKit

/// Skydive's own CarPlay app: a voice screen that starts, pauses and stops the
/// shared session, with lists behind its top buttons. The session keeps running when
/// another app is opened.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPInterfaceControllerDelegate {
    private var controller: CPInterfaceController?
    private var template: CPVoiceControlTemplate?
    private var shown: CarPlayScreen?
    private var updates: Task<Void,Never>?
    private var pages: CarPlayPages?
    /// A list covers the voice screen, which must wait to change.
    private var covered = false
    private var session: SkydiveSession { .shared }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController) {
        self.controller = controller
        controller.delegate = self
        // The backdrop is a night sky, so text has to be light in daytime too.
        controller.prefersDarkUserInterfaceStyle = true
        pages = CarPlayPages(scale:scale) { [weak self] in
            self?.controller?.popToRootTemplate(animated:true,completion:nil)
        }
        show(session.carScreen)
        updates = Task { [weak self] in
            for await screen in Observations({ SkydiveSession.shared.carScreen }) {
                self?.show(screen)
                // CarPlay ignores changes that come too quickly. Wait, then make
                // sure the last one was shown.
                do { try await Task.sleep(for:.milliseconds(700)) } catch { return }
                self?.show(SkydiveSession.shared.carScreen)
            }
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController controller: CPInterfaceController) {
        updates?.cancel(); updates = nil
        pages?.closed(); pages = nil; covered = false
        self.controller = nil; template = nil; shown = nil
        session.stopReading()
        session.carChanged(inFront:false)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        session.carChanged(inFront:true)
        show(session.carScreen)
    }

    // Resume listening while iOS still counts Skydive as open.
    func sceneWillResignActive(_ scene: UIScene) { session.stopReading() }

    func sceneDidEnterBackground(_ scene: UIScene) { session.carChanged(inFront:false) }

    func templateWillAppear(_ appearing: CPTemplate, animated: Bool) {
        guard appearing === template else { return }
        covered = false
        pages?.closed()
    }

    func templateDidAppear(_ appearing: CPTemplate, animated: Bool) {
        guard appearing === template else { return }
        show(session.carScreen)
    }

    private var scale: CGFloat { max(controller?.carTraitCollection.displayScale ?? 2,1) }

    private func open(_ page: CarPlayPages.Page) {
        guard let controller, let pages, !covered else { return }
        covered = true
        controller.pushTemplate(pages.open(page),animated:true) { [weak self] opened, _ in
            guard !opened else { return }
            Task { @MainActor in self?.covered = false }
        }
    }

    private func show(_ screen: CarPlayScreen) {
        guard let controller, !covered else { return }
        // A template's titles can't change, so a new problem needs a new one.
        if let template, let shown, screen.stage != .attention || screen == shown {
            if template.activeStateIdentifier != screen.stage.rawValue {
                template.activateVoiceControlState(withIdentifier:screen.stage.rawValue)
            }
        } else {
            // The first state is the one shown.
            let stages = [screen.stage] + CarPlayScreen.Stage.allCases.filter { $0 != screen.stage }
            let next = CPVoiceControlTemplate(voiceControlStates:stages.map { state($0,screen) })
            next.leadingNavigationBarButtons = [bar("lightbulb.fill",.ideas)]
            next.trailingNavigationBarButtons = [bar("speaker.wave.2.bubble.fill",.replies),bar("info.circle.fill",.status)]
            template = next
            controller.setRootTemplate(next,animated:false,completion:nil)
        }
        shown = screen
    }

    private func state(_ stage: CarPlayScreen.Stage, _ screen: CarPlayScreen) -> CPVoiceControlState {
        let current = stage == screen.stage
        // CarPlay picks the longest title that fits.
        let titles: [String], look: CarPlayArt.Look
        switch stage {
        case .ready: titles = [String(localized:"Tap to start, then say what you need"),String(localized:"Ready to dive?")]; look = .ready
        case .connecting: titles = [String(localized:"Connecting… Stay on this screen"),String(localized:"Connecting…")]; look = .connecting
        case .listening: titles = [String(localized:"Listening · Open any app and keep talking"),String(localized:"Listening")]; look = .listening
        case .working: titles = [String(localized:"Working")]; look = .working
        case .attention:
            titles = [current ? screen.detail : "",String(localized:"Check Skydive on your iPhone")].filter { !$0.isEmpty }
            look = current && screen.paused ? .paused : .attention
        }
        let state = CPVoiceControlState(identifier:stage.rawValue,titleVariants:titles,image:CarPlayArt.emblem(look,scale:scale),
                                        backgroundImage:CarPlayArt.backdrop(look),repeats:true)
        state.actionButtons = (current ? screen.actions : CarPlayScreen.actions(for:stage)).map(button)
        return state
    }

    private func button(_ action: CarPlayScreen.Action) -> CPButton {
        let title: String, symbol: String
        switch action {
        case .start: title = String(localized:"Start session"); symbol = "play.fill"
        case .stop: title = String(localized:"Stop session"); symbol = "stop.fill"
        case .pause: title = String(localized:"Pause"); symbol = "pause.fill"
        case .resume: title = String(localized:"Resume"); symbol = "play.fill"
        }
        // CarPlay calls this off the main thread.
        let button = CPButton(image:UIImage(systemName:symbol) ?? UIImage()) { @Sendable _ in
            Task { @MainActor in SkydiveSession.shared.perform(action) }
        }
        button.title = title
        return button
    }

    private func bar(_ symbol: String, _ page: CarPlayPages.Page) -> CPBarButton {
        CPBarButton(image:UIImage(systemName:symbol) ?? UIImage()) { @Sendable [weak self] _ in
            Task { @MainActor in self?.open(page) }
        }
    }
}
