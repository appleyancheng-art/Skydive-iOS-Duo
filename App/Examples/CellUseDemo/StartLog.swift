import AVFAudio
import CarPlay
import DeviceHubCore
import Network
import UIKit

/// Shows where a session start failed, one small file per attempt. Reading it needs
/// a Mac. Only observes: connecting must work the same without it.
@MainActor final class StartLog {
    static let shared = StartLog()
    private init() {}

    /// Interface names and fixed states only: no addresses, network names or screen contents.
    struct Sample: Encodable, Equatable {
        var step = "phone"
        /// What Skydive asked the user to change.
        var wait: String?
        var stage = ""
        var initialized = false, discovering = false
        var paired = 0, reachable = 0
        var connecting = false, hasSession = false, closing = false
        /// The size of the latest screen image. A CarPlay image is usually wide.
        var image: String?
        /// 1 while CarPlay images arrive, -1 when iOS gives none, -2 when it lists no CarPlay screen.
        var carStatus: Int32 = 0
        var liveActive = false, liveConnected = false
        var background = false, locked = false
        var carScene = false, carAudio = false
        var network = "", interfaces: [String] = []
    }
    struct Moment: Encodable { let atMs: Int; let state: Sample }
    struct Failure: Encodable { let atMs: Int; let error: String; let device: String? }
    struct Record: Encodable {
        let startedAt = Date()
        let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let car: Bool
        /// Missing when iOS suspended or closed Skydive during the start.
        var outcome: String?
        var durationMs = 0
        var shown: String?
        var failures = [Failure]()
        var moments = [Moment]()
        /// How each attempt to reach the service went, by kind of network.
        var media = [[String]]()
        /// When the shortcut or automation took over, or iOS refused to open Shortcuts.
        var shortcut = [String]()
        var route: RouteDiagnostics.Snapshot?
        var transport = [ProbeModel.TransportEvent]()
    }

    private static let directory = URL.applicationSupportDirectory.appending(path:"Starts")
    private let queue = DispatchQueue(label:"skydive.starts",qos:.utility)
    private var record: Record?
    private var origin = 0.0
    private var openingCar = false
    private var file = directory
    private var watcher: Task<Void,Never>?
    private var monitor: NWPathMonitor?
    private var elapsed: Int { Int((ProcessInfo.processInfo.systemUptime-origin)*1000) }

    func begin(_ session: SkydiveSession, car: Bool) {
        if record != nil { finish("replaced") }
        origin = ProcessInfo.processInfo.systemUptime
        record = Record(car:car)
        openingCar = false
        file = Self.directory.appending(path:"start-\(Int(Date().timeIntervalSince1970*1000)).json")
        let monitor = NWPathMonitor()
        monitor.start(queue:queue)
        self.monitor = monitor
        watcher = Task { [weak self] in
            var connectedAt: Int?
            while !Task.isCancelled {
                guard let self else { return }
                self.sample(session)
                if session.live.connected {
                    // Watch a little longer: a session can also drop right away.
                    connectedAt = connectedAt ?? self.elapsed
                    if self.elapsed-connectedAt! > 5000 { await self.close(session,"connected"); return }
                } else if !session.starting && !session.live.active {
                    await self.close(session,connectedAt == nil ? "failed" : "dropped"); return
                } else if self.elapsed > 180_000 {
                    await self.close(session,"timedOut"); return
                }
                do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
            }
        }
    }

    /// The phone connection works; the car's screen comes next.
    func openingCarPlay() { openingCar = true }

    func failed(_ error: Error, device: DeviceHubError? = nil) {
        guard record != nil else { return }
        let name: String
        switch error {
        case let error as GlideReconnectError: name = "reconnect.\(error)"
        case let error as DeviceHubError: name = "device.\(error)"
        case is CancellationError: name = "cancelled"
        // Before the service connects, these are Skydive's own fixed messages.
        case let error as GlideError where record?.moments.last?.state.liveConnected != true: name = error.message
        default:
            // Codes only. A description could quote a server's reply.
            let error = error as NSError
            name = "\(error.domain) \(error.code)"
        }
        record?.failures.append(.init(atMs:elapsed,error:name,device:device.map { "\($0)" }))
        save()
    }

    func shortcut(_ result: String) {
        guard record != nil else { return }
        record?.shortcut.append("\(elapsed) \(result)")
        save()
    }

    func media(_ paths: [String]) {
        guard record != nil else { return }
        record?.media.append(paths)
        save()
    }

    func delete() throws {
        watcher?.cancel(); watcher = nil
        monitor?.cancel(); monitor = nil
        record = nil
        try queue.sync {
            guard FileManager.default.fileExists(atPath:Self.directory.path) else { return }
            try FileManager.default.removeItem(at:Self.directory)
        }
    }

    private func sample(_ session: SkydiveSession) {
        let model = session.model, live = session.live
        var now = Sample()
        now.step = live.active ? "service" : (openingCar ? "carPlay" : "phone")
        now.wait = session.wait.map { "\($0)" }
        now.stage = model.evidence.lastStage.rawValue
        now.initialized = model.initialized
        now.discovering = model.discoveryActive
        now.paired = model.devices.count
        now.reachable = model.devices.filter { $0.reachability == .reachable }.count
        now.connecting = model.connecting
        now.hasSession = model.hasSession
        now.closing = model.closing
        now.image = model.latestFrame.map { "\($0.image.width)x\($0.image.height)" }
        now.carStatus = skydive_carplay_status()
        now.liveActive = live.active
        now.liveConnected = live.connected
        now.background = model.backgrounded
        now.locked = !UIApplication.shared.isProtectedDataAvailable
        now.carScene = UIApplication.shared.connectedScenes.contains { $0 is CPTemplateApplicationScene }
        now.carAudio = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
        if let path = monitor?.currentPath {
            now.network = "\(path.status)" + (path.isExpensive ? " expensive" : "") + (path.isConstrained ? " constrained" : "")
                + " via " + path.availableInterfaces.map { "\($0.name):\($0.type)" }.joined(separator:",")
        }
        now.interfaces = Self.interfaces()
        guard now != record?.moments.last?.state, record != nil, record!.moments.count < 300 else { return }
        record?.moments.append(.init(atMs:elapsed,state:now))
        save()
    }

    /// Interfaces that are up and have an address, such as "en0 v4 v6".
    private static func interfaces() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found = [String:Set<String>]()
        var cursor = list
        while let item = cursor {
            cursor = item.pointee.ifa_next
            guard let address = item.pointee.ifa_addr, item.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            let kind: String
            switch Int32(address.pointee.sa_family) {
            case AF_INET: kind = "v4"
            case AF_INET6: kind = "v6"
            default: continue
            }
            found[String(cString:item.pointee.ifa_name),default:[]].insert(kind)
        }
        return found.map { ([$0.key]+$0.value.sorted()).joined(separator:" ") }.sorted()
    }

    private func close(_ session: SkydiveSession, _ outcome: String) async {
        let id = file
        record?.shown = session.problem.isEmpty ? nil : session.problem
        await session.model.refreshDiagnostics()
        // Another start or a deletion can happen during the wait.
        guard file == id, record != nil else { return }
        record?.route = session.model.routeSnapshot
        record?.transport = session.model.transportEvents
        finish(outcome)
    }

    private func finish(_ outcome: String) {
        record?.outcome = outcome
        save()
        watcher?.cancel(); watcher = nil
        monitor?.cancel(); monitor = nil
        record = nil
    }

    private func save() {
        guard var snapshot = record else { return }
        snapshot.durationMs = elapsed
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        let file = file
        queue.async {
            let fs = FileManager.default
            var directory = file.deletingLastPathComponent()
            try? fs.createDirectory(at:directory,withIntermediateDirectories:true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            // CarPlay can start a session while the iPhone is locked.
            try? data.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            let old = ((try? fs.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? [])
                .sorted { $0.lastPathComponent > $1.lastPathComponent }.dropFirst(20)
            for item in old { try? fs.removeItem(at:item) }
        }
    }
}
