#if DUO_EMBEDDED
import CellUseTunnel
import Foundation
@preconcurrency import NetworkExtension
import PhoneProbeCore

/// Routes 10.7.0.1 back to this iPhone. iOS runs one VPN at a time, so prefer a
/// route another app already supplies (Shadowrocket, LocalDevVPN) over starting
/// Skydive's own tunnel, which would disconnect that app.
@MainActor final class PhoneLoopback {
    private let embedded = CellUseTunnelController(
        providerBundleIdentifier: (Bundle.main.bundleIdentifier ?? "com.example.skydive") + ".tunnel")

    /// Skydive can only turn off its own tunnel.
    var canDisconnect: Bool { embedded.status == .connected }
    var isConnected: Bool { canDisconnect || routeActive }

    private var routeActive: Bool {
        guard let route = try? ConnectionRoute(mode: .localVPN,
            peer: TunnelConfiguration.standard.deviceAddress) else { return false }
        return VPNRouteCheck.status(for: route) == .tunnel
    }

    func connect(displayName: String) async throws {
        if await !ownTunnelRunning() {
            // Another VPN may be reconnecting. Starting ours now would replace it.
            for attempt in 0..<6 {
                try Task.checkCancellation()
                if routeActive { return }
                if attempt < 5 { try await Task.sleep(for: .milliseconds(200)) }
            }
        }
        try Task.checkCancellation()
        guard UserDefaults.standard.bool(forKey:"duo.enableEmbedded") else {
            throw GlideReconnectError.tunnel
        }
        try await embedded.connect(displayName: displayName)
    }

    func disconnect() { embedded.disconnect() }

    /// After a relaunch the tunnel can still be up before the controller has
    /// loaded its profile. Reattach then, so Disconnect keeps working.
    private func ownTunnelRunning() async -> Bool {
        let saved = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        return saved.contains {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == (Bundle.main.bundleIdentifier ?? "") + ".tunnel" &&
            [.connected, .connecting, .reasserting].contains($0.connection.status)
        }
    }
}
#else
import Foundation
import PhoneProbeCore
@MainActor final class PhoneLoopback {
    var canDisconnect: Bool { false }
    var isConnected: Bool {
        guard let route = try? ConnectionRoute(mode:.localVPN,peer:"10.7.0.1") else { return false }
        return VPNRouteCheck.status(for:route) == .tunnel
    }
    func connect(displayName: String) async throws {
        for _ in 0..<20 {
            try Task.checkCancellation()
            if isConnected { return }
            try await Task.sleep(for:.milliseconds(250))
        }
        throw GlideReconnectError.tunnel
    }
    func disconnect() { }
}
#endif
