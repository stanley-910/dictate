import Testing
@testable import dictate

/// Each pair is (as the model writes it, as typed).
struct OxfordCommaTests {
    @Test(arguments: [
        ("I bought apples, pears and plums.", "I bought apples, pears, and plums."),
        ("She is smart, funny and kind.", "She is smart, funny, and kind."),
        ("We need the plan, the budget and the team.", "We need the plan, the budget, and the team."),
        ("Tea, coffee or juice?", "Tea, coffee, or juice?"),
        ("Python, Swift and Rust are fine.", "Python, Swift, and Rust are fine."),
        ("I cooked, cleaned and slept.", "I cooked, cleaned, and slept."),
        ("I like running, swimming and biking.", "I like running, swimming, and biking."),
        ("Red, white, green and blue.", "Red, white, green, and blue."),
        ("Apples, pears and plums are fruit.", "Apples, pears, and plums are fruit."),
    ])
    func added(_ said: String, _ typed: String) {
        #expect(OxfordComma.apply(said) == typed)
    }

    @Test(arguments: [
        "I bought apples, pears, and plums.",
        "Yesterday, I went home and slept.",
        "Yesterday, the dogs and cats ran.",
        "Today, apples and pears are cheap.",
        "However, the plan works and ships.",
        "If it works, ship it and tell me.",
        "When you're done, save it and close the file.",
        "Well, I think so and you agree.",
        "Hi John, thanks and see you.",
        "Okay, cool and thanks.",
        "So, coffee and cake?",
        "I like apples and pears.",
        "After the game ended, fans cheered and left.",
        "East Asians tended to pair by relationships and functions, cows and grass.",
        "Identifying emotional stimuli, both positive and negative, then starting the response.",
        "In Paris, dogs and cats are welcome.",
        "During the war, food and fuel ran short.",
        "Weight stigma, childhood sexual or emotional abuse.",
        // From the history: a numbered label, not a first item.
        "Number one, reliability and validity.",
        "Step two, wash and dry.",
    ])
    func leftAsSaid(_ said: String) {
        #expect(OxfordComma.apply(said) == said)
    }
}
