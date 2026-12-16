import Testing
@testable import hum

/// Each pair is (as the model writes it, as typed).
struct PunctuationTests {
    @Test(arguments: [
        ("I have three things to say colon first the plan semi colon second the budget.",
         "I have three things to say: first the plan; second the budget."),
        ("It works semicolon however it is slow.", "It works; however it is slow."),
        ("Note colon this is important.", "Note: this is important."),
        ("Three things to say, colon, first the plan.", "Three things to say: first the plan."),
        ("The list is as follows colon.", "The list is as follows:"),
        ("The ratio is 3 colon 1.", "The ratio is 3:1."),
        ("Meet at 10 colon 30 tomorrow.", "Meet at 10:30 tomorrow."),
        ("There are 3 colon the plan, the budget and the team.", "There are 3: the plan, the budget and the team."),
        ("It works semi-colon however it is slow.", "It works; however it is slow."),
        ("The ratio is three colon one.", "The ratio is 3:1."),
        ("The ratio is 1 colon 2 colon 3.", "The ratio is 1:2:3."),
        ("A ratio of one colon two colon three.", "A ratio of 1:2:3."),
        ("Note colon usage is up.", "Note: usage is up."),
        // From the history: the model's own "(colon):", and "colon" mentioned.
        ("Validity (colon): Factor analysis fails.", "Validity: Factor analysis fails."),
        ("Validity (colon) factor analysis fails.", "Validity: factor analysis fails."),
        ("Also check the one where I said colon. I think it broke.", "Also check the one where I said colon. I think it broke."),
        ("The steps are as follows colon. First, wash.", "The steps are as follows: First, wash."),
    ])
    func marked(_ said: String, _ typed: String) {
        #expect(Punctuation.apply(said) == typed)
    }

    @Test(arguments: [
        "Add a semicolon at the end of the line.",
        "The colon goes after the key.",
        "Use a double colon to separate them.",
        "Colon cancer screening starts at 45.",
        "She checked her colon health.",
        "Semicolons are rare in prose.",
        "Colonial history and colonels.",
        "Add a semi colon at the end.",
        "Use colon notation.",
        "We discussed colon anatomy.",
    ])
    func leftAsSaid(_ said: String) {
        #expect(Punctuation.apply(said) == said)
    }

    @Test func codeNotationGoesFirst() {
        #expect(Config().postProcess("Call std double colon vector.") == "Call std::vector.")
    }

    /// From history: a filler the model dropped left its commas behind.
    @Test(arguments: [
        ("Does that make sense? Also,, I don't know if this is like a system setting.",
         "Does that make sense? Also, I don't know if this is like a system setting."),
        ("Single signal here? Also,. Why does reuptake happen?", "Single signal here? Also. Why does reuptake happen?"),
        ("Show, like, uh,. Something to show.", "Show, like, uh. Something to show."),
        ("So, , we start.", "So, we start."),
        ("Is it ready, ?", "Is it ready?"),
        ("Wait,!", "Wait!"),
        ("She said \"fine,.\" Then left.", "She said \"fine.\" Then left."),
    ])
    func strayCommas(_ said: String, _ typed: String) {
        #expect(Punctuation.strayCommas(said) == typed)
        #expect(Config().postProcess(said) == typed)
    }

    @Test(arguments: [
        "Nothing natural about it, i.e., the sound.",
        "I got there at 11 p.m., so I stayed.",
        "And then,... nothing.",
        "Get a review on Codex, !6.2",
        "Apples, pears and plums.",
    ])
    func commasKept(_ said: String) {
        #expect(Punctuation.strayCommas(said) == said)
    }

    @Test func strayCommasNamedInRules() {
        #expect(Config().transcript("Also,, I agree.").rules == ["strayCommas"])
    }
}
