import Testing
@testable import dictate

/// Each pair is (as the model writes it, as typed).
struct QuotesTests {
    @Test(arguments: [
        ("How did John B. Watson borrow John Locke's quote blank slate unquote idea?",
         "How did John B. Watson borrow John Locke's \"blank slate\" idea?"),
        ("She said, quote, I'm done, end quote.", "She said, \"I'm done\"."),
        ("He said quote I'll be there. Unquote.", "He said \"I'll be there.\""),
        ("Open quote hello world close quote is the classic.", "\"hello world\" is the classic."),
        ("the flag quote dry run end quotes skips it", "the flag \"dry run\" skips it"),
        ("Quote, blank slate, unquote.", "\"blank slate\"."),
        ("set it to quote one unquote or quote two unquote", "set it to \"one\" or \"two\""),
        ("It ends the end of the quote with quote done end of quote.", "It ends the end of the quote with \"done\"."),
    ])
    func quoted(_ said: String, _ typed: String) {
        #expect(Quotes.apply(said) == typed)
    }

    @Test(arguments: [
        // No end word: no telling where it stops.
        "How did Watson borrow Locke's quote blank slate idea?",
        "And also answer why this time when I used quote",
        // The idiom, with nothing between.
        "his quote unquote friends",
        "his quote-unquote friends",
        // Not the word itself.
        "The misquote was unquoted later.",
        "Get a quote from them, then end quote requests.",
    ])
    func leftAsSaid(_ said: String) {
        #expect(Quotes.apply(said) == said)
    }

    @Test func tooLongIsNotAQuote() {
        let said = "a quote " + Array(repeating: "word", count: Quotes.maxWords + 1).joined(separator: " ") + " unquote"
        #expect(Quotes.apply(said) == said)
    }
}
