#!/bin/bash
set -eu
# Starting a display stream has coincided with system-wide mic silence.
# Require explicit screenshots at every app-side client construction site.
calls=$(grep -h 'NativeSessionClient.deviceHubLive(' Examples/CellUseDemo/*.swift)
test -n "$calls"
if echo "$calls" | grep -vF 'NativeSessionClient.deviceHubLive(probeScreenshots: true)'; then
    echo "Unexpected screen transport" >&2
    exit 1
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Compile the production coordinator against a deterministic phone and tunnel.
sed -e '/^import CellUseRuntime/d' -e '/^import DeviceHub/d' -e '/^import NetworkExtension/d' -e 's/UserDefaults.standard/MockDefaults.shared/g' Examples/CellUseDemo/GlideReconnect.swift > "$tmp/reconnect.swift"
cat > "$tmp/test.swift" <<'SWIFT'
import Foundation
@MainActor final class MockDefaults {
    static let shared = MockDefaults()
    var values = [String:Any]()
    func string(forKey key:String) -> String? { values[key] as? String }
    func set(_ value:Any,forKey key:String) { values[key] = value }
}
struct DeviceSummary {
    struct ID: Equatable { let rawValue:String }
    enum State { case reachable, unavailable }
    let id:ID
    var reachability:State = .reachable
}
struct Frame {
    var skydiveDisplayReady = true, skydiveHasContent = true
    struct Metadata {
        enum Orientation { case portrait, landscape }
        var receivedAt = Date()
        var orientation = Orientation.portrait
    }
    var metadata = Metadata()
    var image = (width:1320,height:2868)
}
// The native side reports CarPlay's state; the test plays it back.
nonisolated(unsafe) var carSelected = false
nonisolated(unsafe) var carStatus: Int32 = 0
func skydive_carplay_select(_ on: Bool) { carSelected = on; carStatus = 0 }
func skydive_carplay_status() -> Int32 { carStatus }
@MainActor final class Tunnel {
    var calls = 0
    func connect(displayName:String) async throws { calls += 1 }
}
@MainActor final class ProbeModel {
    struct Agent { var active = false }
    var agentRun:Agent?
    var latestFrame:Frame?
    var hasSession = false, pairing = false, connecting = false, closing = false
    var initialized = false, backgrounded = false, canStart = true, discoveryActive = false
    var phoneReady:Bool { hasSession && latestFrame?.skydiveDisplayReady == true }
    let localConnection = Tunnel()
    var devices = [DeviceSummary(id:.init(rawValue:"one"))]
    var opened:String?
    var fail = false
    var refusals = 0, refusing = false
    func lastRefusal() async -> Int { refusals }
    var stops = 0
    func stop() async { stops += 1; discoveryActive = false; hasSession = false; latestFrame = nil }
    func prepare() async { initialized = true }
    func startDiscovery() { discoveryActive = true; if refusing { refusals += 1 } }
    func connect(to device:DeviceSummary) {
        opened = device.id.rawValue
        if !fail { hasSession = true; latestFrame = Frame() }
    }
}
@main struct Test {
    @MainActor static func main() async throws {
        let model = ProbeModel()
        try await model.restorePhone()
        precondition(model.opened == "one" && model.readyToStream)
        try await model.restorePhone()
        precondition(model.localConnection.calls == 1)
        model.latestFrame?.metadata.orientation = .landscape
        model.latestFrame?.image = (2853,2007)
        precondition(model.readyToStream)
        model.latestFrame?.skydiveHasContent = false
        precondition(!model.readyToStream)
        model.latestFrame?.skydiveHasContent = true
        model.latestFrame?.skydiveDisplayReady = false
        precondition(!model.readyToStream)
        model.latestFrame = nil
        Task { @MainActor in model.latestFrame = Frame() }
        try await model.restorePhone()
        precondition(model.localConnection.calls == 1)
        model.latestFrame?.metadata.receivedAt = .distantPast
        model.devices.insert(.init(id:.init(rawValue:"two")),at:0)
        try await model.restorePhone()
        precondition(model.localConnection.calls == 2 && model.opened == "one")
        await model.stop()
        model.opened = nil
        model.devices.removeLast()
        do { try await model.restorePhone(); fatalError() } catch GlideReconnectError.choose {}
        precondition(model.opened == nil)
        MockDefaults.shared.values = [:]
        model.devices.append(.init(id:.init(rawValue:"three")))
        do { try await model.restorePhone(); fatalError() } catch GlideReconnectError.choose {}
        model.devices.removeLast()
        model.devices[0].reachability = .unavailable
        let task = Task { try await model.restorePhone() }
        try await Task.sleep(for:.milliseconds(70))
        task.cancel()
        do { try await task.value; fatalError() } catch is CancellationError {}
        precondition(model.opened == nil)
        model.devices[0].reachability = .reachable
        model.fail = true
        do { try await model.restorePhone(); fatalError() } catch GlideReconnectError.unavailable {}
        model.devices = []
        do { try await model.restorePhone(); fatalError() } catch GlideReconnectError.pairing {}
        // A refusal ends the attempt at once, an earlier one doesn't, and a retry works.
        let refused = ProbeModel()
        refused.refusing = true
        refused.devices[0].reachability = .unavailable
        let asked = ContinuousClock.now
        for _ in 0..<2 {
            do { try await refused.restorePhone(); fatalError() } catch GlideReconnectError.refused {}
        }
        precondition(ContinuousClock.now - asked < .seconds(3) && refused.opened == nil)
        refused.refusing = false
        Task { @MainActor in
            try await Task.sleep(for:.milliseconds(500))
            refused.devices[0].reachability = .reachable
        }
        try await refused.restorePhone()
        precondition(refused.readyToStream)
        let idle = ProbeModel()
        idle.initialized = true
        idle.discoveryActive = false
        try await idle.restorePhone()
        precondition(idle.stops == 0 && idle.readyToStream)
        await idle.stop()
        try await idle.restorePhone()
        precondition(idle.readyToStream && idle.opened == "one")
        let opening = Task { try await idle.openCarPlay() }
        try await Task.sleep(for:.milliseconds(90))
        precondition(carSelected)
        // A phone image captured before the switch must not count.
        idle.latestFrame = Frame()
        carStatus = 1
        try await Task.sleep(for:.milliseconds(90))
        var wide = Frame(); wide.image = (850,510)
        // DeviceHub labels every wide image landscape, whichever way the phone is held.
        wide.metadata.orientation = .landscape
        idle.latestFrame = wide
        try await opening.value
        precondition(carSelected && idle.stops == 1)
        try await idle.restorePhone()
        precondition(!carSelected)
        await idle.stop()
        try await idle.restorePhone()
        let absent = Task { try await idle.openCarPlay() }
        try await Task.sleep(for:.milliseconds(90))
        carStatus = -1
        do { try await absent.value; fatalError() } catch GlideReconnectError.carPlay {}
        precondition(!carSelected && !idle.hasSession)
        try await idle.restorePhone()
        let cancelled = Task { try await idle.openCarPlay() }
        try await Task.sleep(for:.milliseconds(90))
        cancelled.cancel()
        do { try await cancelled.value; fatalError() } catch is CancellationError {}
        precondition(!carSelected && !idle.hasSession)
        print("Reconnect, CarPlay switching, cancellation and repeated screenshot sessions passed")
    }
}
SWIFT
swiftc -swift-version 6 "$tmp/reconnect.swift" "$tmp/test.swift" -o "$tmp/test"
"$tmp/test"
