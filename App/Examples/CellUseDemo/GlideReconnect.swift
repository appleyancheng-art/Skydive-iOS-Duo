import CellUseRuntime
import Foundation
import DeviceHubCore
import DeviceHubMedia
import NetworkExtension

enum GlideReconnectError: Error {
    case tunnel, unavailable, choose, pairing, network, geometry, blackScreen, busy, carPlay
    /// iOS turned the connection down at once, as it does while the VPN uses cellular.
    case refused
    /// Refused as well, and without a VPN app the service can't be reached afterwards either.
    case vpnOff
    /// The phone was connected, but not for long enough to start.
    case dropped
    /// The phone is connected but the service can't be reached.
    case offline
}

@MainActor extension ProbeModel {
    var readyToStream: Bool {
        guard phoneReady, let frame = latestFrame else { return false }
        return (0...1.5).contains(-frame.metadata.receivedAt.timeIntervalSinceNow) && frame.skydiveDisplayReady && frame.skydiveHasContent
    }

    // Called only following an explicit Start. Never start pairing here.
    func restorePhone() async throws {
        try Task.checkCancellation()
        // Every session starts on the phone's own screen.
        skydive_carplay_select(false)
        if readyToStream { return }
        guard agentRun?.active != true, !pairing else { throw GlideReconnectError.busy }
        // Allow a returning foreground session to deliver its next frame.
        for _ in 0..<10 where closing || hasSession || connecting {
            try await Task.sleep(for:.milliseconds(150))
            if readyToStream { return }
        }
        guard !closing else { throw GlideReconnectError.busy }
        // Stop already closed the transport. Keep the idle paired client.
        if hasSession || connecting || discoveryActive { await stop() }
        try Task.checkCancellation()
        do { try await localConnection.connect(displayName:"Skydive") }
        catch { try Task.checkCancellation(); throw GlideReconnectError.tunnel }
        try Task.checkCancellation()
        let refusal = await lastRefusal()
        await prepare()
        try Task.checkCancellation()
        guard initialized else { throw GlideReconnectError.network }
        startDiscovery()
        let saved = UserDefaults.standard.string(forKey:"glide.lastPhone")
        for _ in 0..<60 where devices.isEmpty {
            try await Task.sleep(for:.milliseconds(40))
        }
        try Task.checkCancellation()
        guard !devices.isEmpty else { throw GlideReconnectError.pairing }
        let selected: DeviceSummary
        if let saved, let match = devices.first(where:{ $0.id.rawValue == saved }) {
            selected = match
        } else if saved == nil && devices.count == 1 {
            // Upgrade from builds that saved only the connected-once flag.
            selected = devices[0]
        } else {
            throw GlideReconnectError.choose
        }
        do {
            try await waitForPhone(selected,after:refusal)
        } catch {
            if !closing && (hasSession || connecting) { await stop() }
            throw error
        }
    }

    /// Switch a ready session to the CarPlay display.
    func openCarPlay() async throws {
        let phone = latestFrame.map { [$0.image.width,$0.image.height] }
        skydive_carplay_select(true)
        do {
            let start = ContinuousClock.now
            while ContinuousClock.now < start.advanced(by:.seconds(8)) {
                try Task.checkCancellation()
                guard hasSession else { throw GlideReconnectError.unavailable }
                let status = skydive_carplay_status()
                // The first capture can miss while iOS brings the display up.
                if status < 0, ContinuousClock.now > start.advanced(by:.seconds(2)) { break }
                // Don't use readyToStream: CarPlay images are usually landscape.
                if status == 1, let frame = latestFrame,
                   (0...1.5).contains(-frame.metadata.receivedAt.timeIntervalSinceNow),
                   [frame.image.width,frame.image.height] != phone { return }
                try await Task.sleep(for:.milliseconds(40))
            }
            throw GlideReconnectError.carPlay
        } catch {
            skydive_carplay_select(false)
            // A leftover CarPlay image must not pass for the phone's screen.
            if !closing && (hasSession || connecting) { await stop() }
            throw error
        }
    }

    func waitForPhone(_ selected: DeviceSummary, after refusal: Int? = nil) async throws {
        let deadline = ContinuousClock.now.advanced(by:.seconds(25))
        var requested = false, checks = 0
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if requested && readyToStream {
                UserDefaults.standard.set(selected.id.rawValue,forKey:"glide.lastPhone")
                UserDefaults.standard.set(true,forKey:"glide.connectedOnce")
                return
            }
            if !requested, !backgrounded, canStart, discoveryActive,
               let target = devices.first(where:{ $0.id == selected.id && $0.reachability == .reachable }) {
                connect(to:target)
                requested = true
            }
            if requested && !connecting && !hasSession { break }
            // A refused phone isn't tried again until discovery restarts.
            checks += 1
            if !requested, checks % 5 == 0, let refusal, await lastRefusal() > refusal { throw GlideReconnectError.refused }
            if requested && readyToStream { continue }
            try await Task.sleep(for:.milliseconds(40))
        }
        if hasSession, let frame = latestFrame {
            if !frame.skydiveDisplayReady { throw GlideReconnectError.geometry }
            if !frame.skydiveHasContent { throw GlideReconnectError.blackScreen }
        }
        throw GlideReconnectError.unavailable
    }
}
