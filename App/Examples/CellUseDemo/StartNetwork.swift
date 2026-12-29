import Foundation
import Network

/// What a session start needs to know about the network. iOS refuses a new phone
/// connection while the VPN runs over cellular, but an open one survives the change.
/// So the phone connects first, without cellular, and the internet comes after.
@MainActor final class StartNetwork {
    /// What the user has to change before the start can go on.
    enum Wait: Equatable {
        case reopen, lockPhone, cellularOff, internet, vpn

        var title: String {
            switch self {
            case .reopen: String(localized:"Go to the Home Screen and reopen Skydive")
            case .lockPhone: String(localized:"Lock your iPhone, then reopen Skydive")
            case .cellularOff: String(localized:"Turn off cellular data for a moment")
            case .internet: String(localized:"iPhone connected. Turn cellular data on")
            case .vpn: String(localized:"iPhone connected, but OpenAI can’t be reached. Check your VPN")
            }
        }
    }

    static let shared = StartNetwork()
    private let monitor = NWPathMonitor()
    private var changed = ContinuousClock.now
    private init() {
        monitor.pathUpdateHandler = { [weak self] _ in Task { @MainActor in self?.changed = .now } }
        monitor.start(queue:DispatchQueue(label:"skydive.network",qos:.utility))
    }

    /// When cellular data returns, a VPN app sets up its connection again, usually
    /// within a second. Wait until the network has been quiet for that long.
    func settle() async throws {
        let deadline = ContinuousClock.now.advanced(by:.seconds(6))
        while ContinuousClock.now < min(deadline,changed.advanced(by:.seconds(1))) {
            try await Task.sleep(for:.milliseconds(50))
        }
    }

    /// The first physical interface carries the VPN as well. The VPN's own interface
    /// comes before it and doesn't say which one that is.
    var onCellular: Bool {
        monitor.currentPath.availableInterfaces
            .first { [.wifi,.cellular,.wiredEthernet].contains($0.type) }?.type == .cellular
    }

    /// The VPN carries internet traffic, not just the phone connection, and uses cellular.
    var vpnOverCellular: Bool { onCellular && monitor.currentPath.availableInterfaces.first?.type == .other }

    /// A VPN app carries all traffic. Skydive's own tunnel only reaches the phone, which
    /// isn't enough on a car's Wi-Fi without internet.
    var fullVPN: Bool { monitor.currentPath.availableInterfaces.first?.type == .other }

    /// Cellular data can't help when there is a network already.
    var missing: Wait { monitor.currentPath.status == .satisfied && !fullVPN ? .vpn : .internet }

    /// Any answer from the service counts. The system calls a car's Wi-Fi or a VPN
    /// connected even when nothing gets through.
    nonisolated static func online() async -> Bool {
        var request = URLRequest(url:URL(string:"https://chatgpt.com/")!,
                                 cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:4)
        request.httpMethod = "HEAD"
        // A fresh session can't reuse a connection from the previous network.
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        return (try? await session.data(for:request)) != nil
    }
}
