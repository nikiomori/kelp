import AppKit
import Testing

@testable import BuiltinBrowser
@testable import Core

/// The key shows the accounts there are; a grey key a form with none; nothing where there is neither.
@Test(arguments: [
    (0, false, KeyLook.none), (0, true, .empty), (2, false, .accounts(2)), (1, true, .accounts(1))
])
func theKeyShowsWhatThePageHas(_ accounts: Int, _ form: Bool, _ look: KeyLook) {
    #expect(KeyLook(accounts: accounts, form: form) == look)
}

private func entry(
    maker: BrowserPasswords.Chat? = nil, purpose: String? = nil, used: Date? = nil, tags: [String] = [],
    allowed: Date? = nil, rule: BrowserPasswords.Rule = .ask, ruledBy: String? = nil
) -> BrowserPasswords.Entry {
    BrowserPasswords.Entry(
        login: BrowserPasswords.Login(site: "shop.example", username: "ada")!, tags: tags, made: nil, used: used,
        maker: maker, purpose: purpose, user: nil, allowed: allowed, rule: rule, ruledBy: ruledBy)
}

/// Under an account the card says whose it is: on the user's page when it was used or what the agent made it for, on
/// an agent's page what agents may do with it.
@Test(
    arguments: [
        (entry(), nil, "Yours"),
        (entry(used: Date(timeIntervalSince1970: 0)), nil, "Yours · used yesterday"),
        (entry(maker: .init(title: "Cart", agent: "claude"), purpose: "buyer"), nil, "Claude made it · buyer"),
        (entry(maker: .init(title: "Cart", agent: "claude"), purpose: "buyer"), "Claude", "Claude made it"),
        (entry(), "Claude", "Yours · agents ask first"),
        (entry(allowed: .now), "Claude", "Yours · agents may use")
    ] as [(BrowserPasswords.Entry, String?, String)])
func anAccountSaysWhoseItIs(_ entry: BrowserPasswords.Entry, _ agent: String?, _ said: String) {
    let model = KeyCardModel(site: "shop.example", entries: [entry], agent: agent)
    let now = Date(timeIntervalSince1970: 86400)
    #expect(model.detail(entry, names: { $0 == "claude" ? "Claude" : "?" }, now: now) == said)
}

/// A password that asks is the user's to answer in the card; one a tag rules shows the tag.
@Test(
    arguments: [
        (entry(), KeyCardModel.RuleControl.choose(.ask)),
        (entry(allowed: .now), .choose(.use)),
        (entry(rule: .use, ruledBy: BrowserPasswords.Tag.test), .tag(BrowserPasswords.Tag.test)),
        (entry(rule: .hidden, ruledBy: BrowserPasswords.Tag.hidden), .tag(BrowserPasswords.Tag.hidden)),
        (entry(rule: .use), .tag(nil))
    ] as [(BrowserPasswords.Entry, KeyCardModel.RuleControl)])
func aRuleIsChosenOrShowsItsTag(_ entry: BrowserPasswords.Entry, _ control: KeyCardModel.RuleControl) {
    #expect(KeyCardModel.control(entry) == control)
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
