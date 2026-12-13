import Testing
@testable import dictate

/// Each pair is (as the model writes it, as typed).
struct PathsTests {
    /// A made-up disk: folder -> names in it.
    static let folders: [String: [String]] = [
        "/Users/me": ["Developer", "Documents", "dotfiles"],
        "/Users/me/Developer": ["side", "dictate", "ipa-keys"],
        "/Users/me/Developer/side": ["obsidian-plugins", "My Notes"],
        "/Users/me/Developer/dictate": ["Sources", "README.md"],
        "/": ["etc", "usr", "Users"],
        "/etc": ["hosts"],
        "/usr": ["local"],
    ]

    static func apply(_ said: String) -> String {
        Paths.apply(said, home: "/Users/me", list: { folders[$0] })
    }

    @Test(arguments: [
        ("structure inside of home slash developer slash side slash Obsidian dash plugins",
         "structure inside of ~/Developer/side/obsidian-plugins"),
        ("Put it in home slash developer slash side slash obsidian plugins please.",
         "Put it in ~/Developer/side/obsidian-plugins please."),
        ("Open home slash developer slash dictate slash readme dot md.", "Open ~/Developer/dictate/README.md."),
        ("Look in home slash developer slash side slash my notes slash today.",
         "Look in ~/Developer/side/My Notes/today."),
        ("It is at tilde slash dot files, I think.", "It is at ~/dotfiles, I think."),
        ("Edit slash etc slash hosts first.", "Edit /etc/hosts first."),
        ("We need read forward slash write access.", "We need read/write access."),
        ("Home forward slash developer forward slash dictate.", "~/Developer/dictate."),
        // The mark and the word both, from the history.
        ("Language is creative/slash productive.", "Language is creative/productive."),
        ("Language is creative / slash productive.", "Language is creative/productive."),
        ("Language is creative slash/ productive.", "Language is creative/productive."),
        ("Install to slash usr slash local slash bin.", "Install to /usr/local/bin."),
        ("Make home slash developer slash New dash thing slash Src.", "Make ~/Developer/new-thing/src."),
        ("Run dot slash build slash debug slash dictate now.", "Run ./build/debug/dictate now."),
        ("Go up to dot dot slash shared.", "Go up to ../shared."),
        ("It is in Sources slash dictate slash Paths dot swift.", "It is in sources/dictate/paths.swift."),
        ("Edit slash etc slash hosts and slash usr slash local.", "Edit /etc/hosts and /usr/local."),
        ("See home slash dot config slash app.", "See ~/.config/app."),
        ("Needs read slash write access.", "Needs read/write access."),
        ("Yes and slash or no.", "Yes and/or no."),
        ("One line\nhome slash documents\nlast", "One line\n~/Documents\nlast"),
    ])
    func writes(_ said: String, _ typed: String) {
        #expect(Self.apply(said) == typed)
    }

    @Test(arguments: [
        "Use the slash command.",
        "Add a forward slash at the end.",
        "Press forward slash to search.",
        "The term forward slash is common.",
        "Replace forward slash with a dash.",
        "Put forward slash before the name.",
        "Typing forward slash, then the name.",
        "either forward slash or backslash works",
        "We moved forward slash backward on this.",
        "We should slash spending.",
        "They slash prices every winter.",
        "You can slash costs by half.",
        "Type slash and then the name.",
        "It needs a trailing slash.",
        "I went home, slash that, I stayed.",
        "Slash the prices.",
        "No paths here at all.",
    ])
    func leavesProse(_ said: String) {
        #expect(Self.apply(said) == said)
    }

    @Test func flagTurnsItOff() {
        var c = Config()
        #expect(c.postProcess("Needs read slash write access.") == "Needs read/write access.")
        c.paths = false
        #expect(c.postProcess("Needs read slash write access.") == "Needs read slash write access.")
    }
}
