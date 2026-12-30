import Foundation

// The phone.* methods behind Settings › Phone. A phone's page shows the agents, reached through a relay that passes on
// what it can't read (the daemon's PhoneBridge). Agents may not call these, because a pairing link can answer their
// questions.

/// A phone paired with this Mac. `push` is true when the phone takes notifications. `connected` is true while its page
/// holds the Mac's events open, and `used` is when it last called the Mac, by the phone's clock (nil from a Kelp before
/// these, or a phone that hasn't called).
public struct PairedPhone: Codable, Sendable, Equatable, Identifiable {
    public var id: String, name: String, push: Bool
    public var connected: Bool?, used: Date?
    public init(id: String, name: String, push: Bool, connected: Bool? = nil, used: Date? = nil) {
        self.id = id
        self.name = name
        self.push = push
        self.connected = connected
        self.used = used
    }
}

/// What holds Tailscale's setup up, where Kelp knows it: the tailnet has HTTPS off, another site has the page's port,
/// or Tailscale gave no answer in time.
public enum TailscaleHold: String, Codable, Sendable, CaseIterable {
    case httpsOff, portTaken, noAnswer
}

/// Tailscale's setup steps on this Mac, as Kelp last checked them: installed, signed in, and serving the page (which
/// needs the tailnet's HTTPS certificates). `hold` is what the first step not done waits for, `approve` the page where
/// Tailscale turns HTTPS on for this Mac's tailnet, and `phone` says a phone or tablet is in the tailnet too (nil
/// while Kelp can't tell).
public struct TailscaleSteps: Codable, Sendable, Equatable {
    public var installed: Bool, signedIn: Bool, serving: Bool
    public var hold: TailscaleHold?, approve: String?, phone: Bool?
    public init(
        installed: Bool = false, signedIn: Bool = false, serving: Bool = false, hold: TailscaleHold? = nil,
        approve: String? = nil, phone: Bool? = nil
    ) {
        self.installed = installed
        self.signedIn = signedIn
        self.serving = serving
        self.hold = hold
        self.approve = approve
        self.phone = phone
    }
    /// Where Tailscale is downloaded, and where the tailnet's admin console turns HTTPS certificates on.
    public static let download = "https://tailscale.com/download/mac"
    public static let certificates = "https://login.tailscale.com/admin/dns"
}

/// The phone bridge as it is now. `relay` is the relay's address, nil while it is off. `connected` says the relay holds
/// this Mac's connection, and otherwise `error` says why not. `link` is what a new phone opens to pair, until
/// `linkUntil` or until the first phone pairs. `via` is how a phone reaches this Mac ("relay", "tailscale", "address"),
/// nil while the bridge is off. `connected` then means the relay's connection, or this Mac's own server being up (and
/// Tailscale serving it). `address` is where a phone opens the page, once known.
public struct PhoneState: Codable, Sendable, Equatable {
    public var relay: String?, connected: Bool, error: String?
    public var link: String?, linkUntil: Date?
    public var via: String?, address: String?
    /// Where Tailscale's setup stands, while Tailscale is the way phones connect.
    public var tailscale: TailscaleSteps?
    public var phones: [PairedPhone]
    public init(
        relay: String? = nil, connected: Bool = false, error: String? = nil, link: String? = nil,
        linkUntil: Date? = nil, via: String? = nil, address: String? = nil, tailscale: TailscaleSteps? = nil,
        phones: [PairedPhone] = []
    ) {
        self.tailscale = tailscale
        self.via = via
        self.address = address
        self.relay = relay
        self.connected = connected
        self.error = error
        self.link = link
        self.linkUntil = linkUntil
        self.phones = phones
    }
}

/// The phone bridge as it is now, sent to whoever watches `phone`.
public struct PhoneEvent: RPCEvent, Equatable {
    public static let name = "event.phone"
    public var state: PhoneState
    public init(state: PhoneState) {
        self.state = state
    }
}

/// Sent to Kelp's windows the moment a phone pairs, so the Mac says so: a pairing nobody expected gets noticed.
public struct PhonePairedEvent: RPCEvent, Equatable {
    public static let name = "event.phonePaired"
    public var phone: PairedPhone
    public init(phone: PairedPhone) {
        self.phone = phone
    }
}

/// Sent to Kelp's windows when a phone opens a link here: it becomes a tab of the browser, behind the one in front.
public struct PhoneLinkEvent: RPCEvent, Equatable {
    public static let name = "event.phoneLink"
    public var url: String
    public init(url: String) {
        self.url = url
    }
}

/// Sent to one of Kelp's windows for a phone that reads a chat in another language: macOS translates only for an app,
/// and the window keeps the chat's switch. It answers with `PhoneTranslated`.
public struct PhoneTranslateEvent: RPCEvent, Equatable {
    public static let name = "event.phoneTranslate"
    /// What the answer names.
    public var request: String
    public var session: String
    /// Where the phone put the chat's switch. nil when it stays.
    public var on: Bool?
    /// What the agent said, to be translated, the newest first.
    public var texts: [String]?
    /// What it asks now, whose words the answer has among its texts.
    public var asks: [AskWords]?
    public init(
        request: String, session: String, on: Bool? = nil, texts: [String]? = nil, asks: [AskWords]? = nil
    ) {
        self.request = request
        self.session = session
        self.on = on
        self.texts = texts
        self.asks = asks
    }
}

/// The window's answer to `PhoneTranslateEvent`.
public struct PhoneTranslated: InternalMethod {
    public static let name = "phone.translated"
    public typealias Result = Done
    public var request: String
    /// Each text by what it was before. One that couldn't be translated isn't there.
    public var texts: [String: String]
    /// True when this Mac doesn't have the languages yet.
    public var lacks: Bool?
    public init(request: String, texts: [String: String] = [:], lacks: Bool? = nil) {
        self.request = request
        self.texts = texts
        self.lacks = lacks
    }
}

/// Returns the bridge to phones as it is now.
public struct PhoneStatus: InternalMethod {
    public static let name = "phone.status"
    public typealias Result = PhoneState
    public init() {}
}
/// Asks Tailscale again now instead of at the next minute's check, and returns the bridge as that check left it.
public struct PhoneCheck: InternalMethod {
    public static let name = "phone.check"
    public typealias Result = PhoneState
    public init() {}
}
/// Makes a new pairing link for one phone, valid for ten minutes. The previous link stops working.
public struct PhonePair: InternalMethod {
    public static let name = "phone.pair"
    public typealias Result = PhoneState
    public init() {}
}
/// Forgets the phone `device`, so its key stops opening anything.
public struct PhoneUnpair: InternalMethod {
    public static let name = "phone.unpair"
    public typealias Result = PhoneState
    public var device: String
    public init(device: String) {
        self.device = device
    }
}

/// How long the link to a shared chat works.
public enum ShareTime: String, Codable, Sendable, CaseIterable {
    case hour, day, week
    public var seconds: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 86400
        case .week: 7 * 86400
        }
    }
}

/// A chat that anyone with its link can read, until `until`.
public struct SharedChat: Codable, Sendable, Equatable {
    public var session: String, until: Date
    public init(session: String, until: Date) {
        self.session = session
        self.until = until
    }
}

/// The chats shared now, sent to whoever watches `shares`. It carries no links: a link is told once, to who made it.
public struct SharedChatsEvent: RPCEvent, Equatable {
    public static let name = "event.sharedChats"
    public var chats: [SharedChat]
    public init(chats: [SharedChat]) {
        self.chats = chats
    }
}

/// Makes a link that shows what is asked and answered in the chat `id`, to anyone who has the link, for `time`. The
/// chat's earlier link stops working. Refused while phones have no address to reach this Mac at.
public struct PhoneShare: InternalMethod {
    public static let name = "phone.share"
    public struct Result: Codable, Sendable, Equatable {
        public var link: String, until: Date
        public init(link: String, until: Date) {
            self.link = link
            self.until = until
        }
    }
    public var id: String, time: ShareTime
    public init(id: String, time: ShareTime) {
        self.id = id
        self.time = time
    }
}
/// Stops the link of the chat `id`.
public struct PhoneUnshare: InternalMethod {
    public static let name = "phone.unshare"
    public typealias Result = Done
    public var id: String
    public init(id: String) {
        self.id = id
    }
}

extension Session {
    /// Whether Kelp reads the turns of this agent's conversations.
    public static func readsTurns(of agent: String?) -> Bool {
        [
            claudeAgent, codexAgent, "omp", "pi", "grok", "antigravity", "copilot", "opencode", "kilo", "droid", "qwen",
            "crush", "cursor", "muse", "fx", "hermes"
        ].contains(agent) || Bot.id(ofAgent: agent) != nil
    }
}
