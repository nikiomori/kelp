import AppKit
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import Core
@testable import CorePasswords

private func entry(
    maker: BrowserPasswords.Chat? = nil, purpose: String? = nil, used: Date? = nil,
    rule: BrowserPasswords.Rule = .ask
) -> BrowserPasswords.Entry {
    BrowserPasswords.Entry(
        login: BrowserPasswords.Login(site: "shop.example", username: "ada")!, made: nil, used: used,
        maker: maker, purpose: purpose, user: nil, rule: rule)
}

/// Under an account the card says whose it is: on the user's page when it was used or what the agent made it for, on
/// an agent's page what agents may do with it.
@Test(
    arguments: [
        (entry(), nil, "Yours"),
        (entry(used: Date(timeIntervalSince1970: 0)), nil, "Yours · used yesterday"),
        (entry(maker: .init(title: "Cart", agent: "claude"), purpose: "buyer"), nil, "Claude made it · buyer"),
        (entry(maker: .init(title: "Cart", agent: "claude"), purpose: "buyer"), "Claude", "Claude made it"),
        (entry(), "Claude", "Yours · agents ask you first"),
        (entry(rule: .use), "Claude", "Yours · agents may use")
    ] as [(BrowserPasswords.Entry, String?, String)])
func anAccountSaysWhoseItIs(_ entry: BrowserPasswords.Entry, _ agent: String?, _ said: String) {
    let model = KeyCardModel(site: "shop.example", entries: [entry], agent: agent)
    let now = Date(timeIntervalSince1970: 86400)
    #expect(model.detail(entry, names: { $0 == "claude" ? "Claude" : "?" }, now: now) == said)
}

/// The text stops short of the key while it shows, and takes the room back when it hides.
@MainActor @Test func theAddressLeavesRoomForTheKey() {
    let field = AddressField(frame: NSRect(x: 0, y: 0, width: 300, height: 22))
    let cell = field.cell as? AddressField.Cell
    let full = cell?.drawingRect(forBounds: field.bounds).width ?? 0
    let key = NSButton(title: "2", target: nil, action: nil)
    field.hold(key)
    let room = key.fittingSize.width
    #expect((cell?.drawingRect(forBounds: field.bounds).width ?? 0) < full - room)
    key.isHidden = true
    field.fitAccessory()
    #expect(cell?.drawingRect(forBounds: field.bounds).width == full)
}
