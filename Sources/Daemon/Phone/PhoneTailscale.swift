import Core
import CorePhone
import Foundation

/// Drives Tailscale's own command line, which serves a port of this Mac inside the user's tailnet over HTTPS with a
/// real certificate. A phone on the same tailnet then reaches the Mac directly. The page gets a port of its own (8443),
/// so a site that the user already serves at the root of the Mac's name stays theirs.
struct PhoneTailscale: Sendable {
    let store: Store
    var executable: @Sendable () -> String? = { PhoneTailscale.program }
    /// How long Tailscale has to answer. `serve` with HTTPS off prints where to turn it on, then waits for that.
    var patience: TimeInterval = 15
    /// A route is owned only if Kelp recorded the intent before publishing it. Keys identify the tailnet host.
    static let ownersKey = "phone.tailscale.routes"

    func owners() throws -> [String: UInt16] {
        try store.daemonState(Self.ownersKey, as: [String: UInt16].self) ?? [:]
    }

    struct Failed: Error, Equatable {
        var message: String
        var steps = TailscaleSteps()
    }
    static let httpsPort = 8443

    /// The path to the `tailscale` program, found on the login shell's PATH (Homebrew) or else inside Tailscale.app.
    static var program: String? {
        let app = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        return LoginPath.find("tailscale") ?? (FileManager.default.isExecutableFile(atPath: app) ? app : nil)
    }

    /// Reads this Mac's address in its tailnet from `tailscale status --json`. Returns nil while Tailscale isn't
    /// connected.
    static func address(status: Data, requireRunning: Bool = true) -> String? {
        struct Status: Decodable {
            struct Node: Decodable { var DNSName: String? }
            var BackendState: String?
            var `Self`: Node?
        }
        let read = Log.session.attempt("reading Tailscale's status") {
            try JSONDecoder().decode(Status.self, from: status)
        }
        guard let status = read,
            !requireRunning || status.BackendState == "Running",
            let name = status.`Self`?.DNSName?.trimmingCharacters(in: ["."]), !name.isEmpty
        else { return nil }
        return "https://\(name):\(httpsPort)"
    }

    /// Whether `tailscale status --json` lists a phone or tablet in the tailnet, on or not.
    static func hasPhone(status: Data) -> Bool {
        struct Status: Decodable {
            struct Node: Decodable { var OS: String? }
            var Peer: [String: Node]?
        }
        let read = Log.session.attempt("reading Tailscale's devices") {
            try JSONDecoder().decode(Status.self, from: status)
        }
        return read?.Peer?.values.contains { ["ios", "ipados", "android"].contains($0.OS?.lowercased()) } == true
    }

    /// nil when Tailscale didn't say.
    func seesPhone() -> Bool? {
        guard let program = executable() else { return nil }
        return Log.session.attempt("asking Tailscale for its devices") {
            Self.hasPhone(status: try Subprocess.output([program, "status", "--json"], cwd: "/", timeLimit: patience))
        }
    }

    /// The page where Tailscale says HTTPS is turned on for the tailnet, which `tailscale serve` prints while it's off.
    /// Only Tailscale's own console counts: Settings opens it.
    static func approval(in output: String) -> String? {
        output.firstMatch(of: /https:\/\/login\.tailscale\.com\/[^\s"'<>]+/).map { String($0.0) }
    }

    enum Route { case available, phone, occupied }

    /// Only an exclusively private HTTPS root for our loopback target can be advertised or removed.
    struct Config: Decodable {
        var TCP: [String: JSONValue]?, Web: [String: JSONValue]?, AllowFunnel: [String: Bool]?,
            Foreground: [String: Config]?

        func route(host: String, target: String) -> Route {
            let port = String(PhoneTailscale.httpsPort), hostPort = "\(host):\(port)"
            if Foreground?.values.contains(where: { $0.route(host: host, target: target) != .available }) == true
                || AllowFunnel?.contains(where: { $0.key.hasSuffix(":\(port)") && $0.value }) == true
            {
                return .occupied
            }
            let sites = Web?.filter { $0.key.hasSuffix(":\(port)") } ?? [:]
            guard TCP?[port] != nil || !sites.isEmpty else { return .available }
            let site = JSONValue.object(["Handlers": .object(["/": .object(["Proxy": .string(target)])])])
            return TCP?[port] == .object(["HTTPS": .bool(true)]) && sites == [hostPort: site] ? .phone : .occupied
        }
    }

    private static func route(
        _ program: String, address: String, target: String, patience: TimeInterval = 15
    ) throws -> Route {
        guard let host = URL(string: address)?.host else { return .occupied }
        let data = try Subprocess.output([program, "serve", "status", "--json"], cwd: "/", timeLimit: patience)
        return try JSONDecoder().decode(Config?.self, from: data)?.route(host: host, target: target) ?? .available
    }

    func serve(_ port: UInt16) -> Result<String, Failed> {
        guard let program = executable() else {
            return .failure(Failed(message: "Tailscale isn't installed on this Mac."))
        }
        var steps = TailscaleSteps(installed: true)
        do {
            let status = try Subprocess.output([program, "status", "--json"], cwd: "/", timeLimit: patience)
            guard let address = Self.address(status: status) else {
                return .failure(Failed(message: "Tailscale isn't connected. Open Tailscale and sign in.", steps: steps))
            }
            steps.signedIn = true
            let target = "http://127.0.0.1:\(port)"
            var owners = try owners()
            if let previous = owners[address], previous != port {
                try Self.remove(program, address: address, port: previous)
                owners.removeValue(forKey: address)
                try store.setDaemonState(Self.ownersKey, owners)
            }
            switch try Self.route(program, address: address, target: target, patience: patience) {
            case .occupied:
                if owners.removeValue(forKey: address) != nil {
                    try store.setDaemonState(Self.ownersKey, owners.isEmpty ? nil : owners)
                }
                steps.hold = .portTaken
                return .failure(
                    Failed(message: "Tailscale port \(Self.httpsPort) already serves another site.", steps: steps))
            case .phone: break   // An exact pre-existing route can be borrowed without taking ownership.
            case .available:
                if owners[address] != port {
                    owners[address] = port
                    try store.setDaemonState(Self.ownersKey, owners)
                }
                let result = try Subprocess.run(
                    [program, "serve", "--bg", "--https=\(Self.httpsPort)", target], cwd: "/",
                    env: ProcessInfo.processInfo.environment, timeLimit: patience)
                // With HTTPS off it prints where to turn it on, then waits for that until its time runs out, or ends
                // with status 0.
                let said = String(decoding: result.stdout + result.stderr, as: UTF8.self)
                steps.approve = Self.approval(in: said)
                if steps.approve != nil || result.timedOut || result.status != 0 {
                    let output = result.stderr.isEmpty ? result.stdout : result.stderr
                    let off = steps.approve != nil || said.contains("not enabled on your tailnet")
                    steps.hold = off ? .httpsOff : result.timedOut ? .noAnswer : nil
                    let reason =
                        ProgramError.firstSentence(String(decoding: output, as: UTF8.self))
                        ?? (result.timedOut
                            ? "Tailscale timed out publishing the page."
                            : "Tailscale serve exited with status \(result.status).")
                    return .failure(Failed(message: reason, steps: steps))
                }
                let current = try Subprocess.output([program, "status", "--json"], cwd: "/", timeLimit: patience)
                guard Self.address(status: current) == address,
                    try Self.route(program, address: address, target: target, patience: patience) == .phone
                else {
                    return .failure(
                        Failed(message: "Tailscale hasn't confirmed the private phone route.", steps: steps))
                }
            }
            return .success(address)
        } catch {
            let ended = error as? ProgramError
            // Stopped by the time limit, having said nothing.
            if let ended, [SIGTERM, SIGKILL].contains(ended.status), ended.stderr.isEmpty {
                steps.hold = .noAnswer
                return .failure(Failed(message: "Tailscale didn't answer.", steps: steps))
            }
            return .failure(Failed(message: ended?.message ?? error.localizedDescription, steps: steps))
        }
    }

    /// Returns true if another profile still has a recorded publication. Its config is visible only when selected.
    func withdraw(leavingLiveKelp: Bool = false) throws -> Bool {
        var owners = try owners()
        guard !owners.isEmpty else { return false }
        guard let program = executable() else {   // Tailscale is gone, and its routes with it
            try store.setDaemonState(Self.ownersKey, nil as [String: UInt16]?)
            return false
        }
        let status = try Subprocess.output([program, "status", "--json"], cwd: "/", timeLimit: 15)
        guard let address = Self.address(status: status, requireRunning: false), let port = owners[address] else {
            return true
        }
        if try !leavingLiveKelp || !Self.kelpServes(port) { try Self.remove(program, address: address, port: port) }
        owners.removeValue(forKey: address)
        try store.setDaemonState(Self.ownersKey, owners.isEmpty ? nil : owners)
        return !owners.isEmpty
    }

    /// Whether a Kelp's phone page answers on `port` of this Mac now.
    static func kelpServes(_ port: UInt16) throws -> Bool {
        let page = try Subprocess.run(
            ["/usr/bin/curl", "-sf", "-m", "2", "http://127.0.0.1:\(port)/"], cwd: "/", env: [:], timeLimit: 5)
        return page.status == 0 && String(decoding: page.stdout, as: UTF8.self).contains("id=\"a-retry\"")
    }

    private static func remove(_ program: String, address: String, port: UInt16) throws {
        guard try route(program, address: address, target: "http://127.0.0.1:\(port)") == .phone else { return }
        _ = try Subprocess.checked(
            [program, "serve", "--https=\(httpsPort)", "--set-path=/", "off"], cwd: "/", timeLimit: 15)
    }
}

extension Result where Success == String, Failure == PhoneTailscale.Failed {
    /// Returns every step as done when Tailscale serves the page, or else the steps as far as Tailscale got.
    var steps: TailscaleSteps {
        switch self {
        case .success: TailscaleSteps(installed: true, signedIn: true, serving: true)
        case .failure(let why): why.steps
        }
    }
}
