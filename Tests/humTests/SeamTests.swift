import Testing
@testable import hum

struct SeamTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let left: String, right: String, probe: String
        let mended: (String, String)
        var testDescription: String { "\(left) | \(right)" }
    }

    static let cases: [Case] = [
        // The probe runs on with a comma: the stop becomes it.
        Case(left: "People do not look at the room size at all.", right: "So, my plan is to show it.",
             probe: "do not look at the room size at all, so my plan is to",
             mended: ("People do not look at the room size at all,", "so, my plan is to show it.")),
        // No punctuation in the probe: the stop just goes.
        Case(left: "and nobody notices until.", right: "Somebody shows up.",
             probe: "nobody notices until somebody shows up with",
             mended: ("and nobody notices until", "somebody shows up.")),
        // A word the pieces dropped at the cut comes back.
        Case(left: "Thirty minutes is too long for a quick check in.", right: "15 minutes would be enough.",
             probe: "too long for a quick check in, and 15 minutes would probably",
             mended: ("Thirty minutes is too long for a quick check in and", "15 minutes would be enough.")),
        // "I" keeps its capital.
        Case(left: "We could try that.", right: "I think it works.",
             probe: "we could try that, I think it works",
             mended: ("We could try that,", "I think it works.")),
        Case(left: "We could try that.", right: "I'm sure it works.",
             probe: "we could try that I'm sure it works",
             mended: ("We could try that", "I'm sure it works.")),
        // So does a name the probe capitalizes mid-sentence.
        Case(left: "The growth is strongest in.", right: "Germany and Japan.",
             probe: "the growth is strongest in Germany and Japan where",
             mended: ("The growth is strongest in", "Germany and Japan.")),
        // And an acronym.
        Case(left: "Then we call the.", right: "API twice.",
             probe: "then we call the api twice",
             mended: ("Then we call the", "API twice.")),
        // No stop at the end of the left piece: a word it lost still comes back,
        Case(left: "You can just answer", right: "In one go.",
             probe: "you can just answer it in one go",
             mended: ("You can just answer it", "in one go.")),
        // and a capital the right piece started with comes down,
        Case(left: "and then the", right: "Duplicate goes away.",
             probe: "and then the duplicate goes away",
             mended: ("and then the", "duplicate goes away.")),
        // after its own comma too.
        Case(left: "We tried it,", right: "But it failed.",
             probe: "we tried it but it failed",
             mended: ("We tried it,", "but it failed.")),
    ]

    /// The probe ends a sentence there, or cannot be lined up: left alone.
    static let kept: [(String, String, String)] = [
        ("I know this looks worse.", "However, the trend is up.", "I know this looks worse. However, the trend is up"),
        ("It has very little memory.", "The support team says", "very little memory? The support team says"),
        ("It has very little memory.", "The support team says", "something else entirely was heard here"),
        // Only the word at the cut matches, nothing next to it.
        ("It has very little memory.", "The support team says", "all of the memory the cat said"),
        // Two places fit equally well.
        ("Go.", "Go.", "go go go go"),
        // Not a full stop: a question stays a question.
        ("Is that right?", "So we go.", "is that right so we go"),
        ("And then he said...", "So we went.", "and then he said so we went"),
        // The cut word itself is not where the probe has it.
        ("It was good.", "Then we left.", "it was great then we left"),
    ]

    @Test(arguments: cases)
    func mends(_ c: Case) {
        let out = Seam.mend(c.left, c.right, probe: c.probe)
        #expect(out.0 == c.mended.0)
        #expect(out.1 == c.mended.1)
    }

    @Test(arguments: kept.indices)
    func keeps(_ i: Int) {
        let (left, right, probe) = Self.kept[i]
        let out = Seam.mend(left, right, probe: probe)
        #expect(out.0 == left)
        #expect(out.1 == right)
    }

    /// The last seam decoded with the tail: lined up on the piece's last
    /// words, the rest taken as the model heard it in context.
    @Test func splicesTheTailOnInContext() throws {
        // The piece lost "it" at the cut and ended a sentence there; in context neither happens.
        let a = try #require(Seam.splice("You can just answer.", "you can just answer it in one go and the duplicate goes."))
        #expect(a.left == "You can just answer")
        #expect(a.rest == "it in one go and the duplicate goes.")
        // A real sentence break stays one.
        let b = try #require(Seam.splice("Then it stopped.", "then it stopped. After that, nothing."))
        #expect(b.left == "Then it stopped.")
        #expect(b.rest == "After that, nothing.")
        // A comma the context adds is taken, and the piece keeps its own words before it.
        let c = try #require(Seam.splice("I looked at Sanger sequencing.", "at sanger sequencing, which is older"))
        #expect(c.left == "I looked at Sanger sequencing,")
        #expect(c.rest == "which is older")
        // Nothing after the piece: the rest is empty.
        #expect(Seam.splice("one two three.", "two three.")?.rest == "")
    }

    /// Lined up when the piece heard its last words a little differently.
    @Test func splicesAcrossSmallDifferences() throws {
        // A letter off.
        let a = try #require(Seam.splice("We need two answer.", "we need two answers for this one"))
        #expect(a.left == "We need two answers")
        #expect(a.rest == "for this one")
        // A half word at the cut that only the piece has: dropped, the context's reading kept.
        let b = try #require(Seam.splice("Send it to the team wh.", "send it to the team when it is done"))
        #expect(b.left == "Send it to the team")
        #expect(b.rest == "when it is done")
        // Exact still wins over loose.
        #expect(Seam.splice("go to the store.", "go to the store, then home")?.rest == "then home")
        #expect(Seam.same("answer", "answers", loose: true))
        #expect(!Seam.same("cat", "cot", loose: true))
        #expect(!Seam.same("answer", "answers", loose: false))
    }

    /// No sure place to join: the words are not there, or are there twice.
    @Test func splicesOnlyWhenSure() {
        #expect(Seam.splice("the cat sat.", "a dog ran off") == nil)
        #expect(Seam.splice("go on.", "go on and go on and stop") == nil)
        // One matching word is not enough when the piece has more.
        #expect(Seam.splice("the end.", "end of it") == nil)
        #expect(Seam.splice("", "anything") == nil)
    }
}
