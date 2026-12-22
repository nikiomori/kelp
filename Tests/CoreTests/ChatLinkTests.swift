import Core
import Testing

@Test(
    arguments: [
        ("kelp://session/3F2A91C4", "3F2A91C4"), ("[Sync retries](kelp://session/3F2A91C4)", "3F2A91C4"),
        ("kelp://session/3F2A91C4).", "3F2A91C4"), ("kelp://open?path=/etc/hosts", nil),
        ("https://a.example/?u=kelp://session/3F2A91C4", nil), ("kelp://session/../x", nil), ("Sync retries", nil)
    ] as [(String, String?)])
func aLinkNamesItsChat(link: String, id: String?) { #expect(ChatLink.target(link) == id) }

@Test(arguments: [("Sync retries", "Sync retries"), ("Fix [WIP]\nnow", "Fix WIP now")])
func aChatsLinkCarriesItsNameOnOneLine(title: String, name: String) {
    let link = ChatLink.text(title: title, id: "3F2A91C4-0000-4000-8000-000000000000")
    #expect(link == "[\(name)](kelp://session/3F2A91C4)")
    #expect(ChatLink.target(link) == "3F2A91C4")
}
