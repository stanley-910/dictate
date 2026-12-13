import Testing
@testable import dictate

/// Each pair is (as the model writes it, as typed).
struct QuotesTests {
    @Test(arguments: [
        ("How did John B. Watson borrow John Locke's quote blank slate unquote idea?",
         "How did John B. Watson borrow John Locke's \"blank slate\" idea?"),
        ("She said, quote, I'm done, end quote.", "She said, \"I'm done.\""),
        ("She said, quote, I agree, unquote.", "She said, \"I agree.\""),
        ("She said, quote, I agree. Unquote.", "She said, \"I agree.\""),
        ("He called it, quote, fine, unquote, but I disagree.", "He called it \"fine\", but I disagree."),
        ("His quote unquote friends arrived late.", "His \"friends\" arrived late."),
        ("He called them quote unquote experts at every meeting.", "He called them \"experts\" at every meeting."),
        ("It was an emotional quote unquote gut reaction.", "It was an emotional \"gut reaction\"."),
        ("Call it, in quotes, progress.", "Call it \"progress\"."),
        ("Call it, scare quotes, progress.", "Call it \"progress\"."),
        ("He called it scare quotes safe.", "He called it \"safe\"."),
        ("He said quote I'll be there. Unquote.", "He said \"I'll be there.\""),
        ("Open quote hello world close quote is the classic.", "\"hello world\" is the classic."),
        ("the flag quote dry run end quotes skips it", "the flag \"dry run\" skips it"),
        ("Quote, blank slate, unquote.", "\"blank slate\"."),
        ("set it to quote one unquote or quote two unquote", "set it to \"one\" or \"two\""),
        ("It ends the end of the quote with quote done end of quote.", "It ends the end of the quote with \"done\"."),
        // From the history: pause commas go, a lone quote set off by commas
        // runs to the next mark, and "quote unquote X" quotes X.
        ("Where an earlier stimulus changes the response you have to a later one, like recognizing, quote, nurse, unquote, faster after, quote, doctor.",
         "Where an earlier stimulus changes the response you have to a later one, like recognizing \"nurse\" faster after \"doctor\"."),
        ("Group of things humans treat as the same kind, like, quote, dog or quote unquote, fruit.",
         "Group of things humans treat as the same kind, like \"dog\" or \"fruit\"."),
        ("Changing how you think about a situation to change how you feel. Quote When I want to feel less negative emotion, I change the way I'm thinking about the situation.",
         "Changing how you think about a situation to change how you feel. \"When I want to feel less negative emotion, I change the way I'm thinking about the situation.\""),
        ("Controlling your emotions by not expressing them. Quote unquote I keep my emotions to myself.",
         "Controlling your emotions by not expressing them. \"I keep my emotions to myself.\""),
        ("Also, quote, bullet, unquote, no longer works.", "Also, \"bullet\" no longer works."),
        ("his quote unquote friends", "his \"friends\""),
        ("his quote-unquote friends, who left", "his \"friends\", who left"),
        ("Quote, I'm done.", "\"I'm done.\""),
        ("She said, open quotes, hello, close quotes.", "She said, \"hello.\""),
        ("The flag open quotes dry run end quote skips it", "The flag \"dry run\" skips it"),
    ])
    func quoted(_ said: String, _ typed: String) {
        #expect(Quotes.apply(said) == typed)
    }

    @Test(arguments: [
        // No end word: no telling where it stops.
        "How did Watson borrow Locke's quote blank slate idea?",
        "And also answer why this time when I used quote",
        "Can I quote you on that?",
        "Here's my favorite quote, it's from Locke.",
        "I liked it, quote the price to them.",
        "The quote, which I love, is short.",
        // The idiom, with nothing after.
        "his quote unquote",
        // Not the word itself.
        "The misquote was unquoted later.",
        "Get a quote from them, then end quote requests.",
        "Quote Shakespeare directly.",
        "Quote John Locke in the introduction.",
        "Use scare quotes sparingly.",
        "Put it in quotes.",
        "Words in quotes, like this one, stand out.",
        "Scare quotes are overused.",
        "I hate scare quotes in essays.",
        "Avoid scare quotes when you can.",
        "People overuse scare quotes, honestly.",
        "She wrote it, in quotes, on the board.",
        "The title, in quotes, appears first.",
        "Typographers call them open quotes and close quotes.",
    ])
    func leftAsSaid(_ said: String) {
        #expect(Quotes.apply(said) == said)
    }

    @Test func tooLongIsNotAQuote() {
        let said = "a quote " + Array(repeating: "word", count: Quotes.maxWords + 1).joined(separator: " ") + " unquote"
        #expect(Quotes.apply(said) == said)
    }
}
