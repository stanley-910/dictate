import Testing
@testable import dictate

/// Whole-pipeline cases, where one rule's output meets the next rule.
struct PipelineTests {
    @Test(arguments: [
        ("Quote bullet unquote no longer works.", "\"bullet\" no longer works."),
        ("Also, quote, bullet, unquote, no longer works.", "Also, \"bullet\" no longer works."),
        ("Bullet red, bullet green.", "- Red\n- Green"),
        ("Bullet red, bullet green and bullet blue.", "- Red\n- Green\n- Blue"),
        ("Needs: number one competence, number two autonomy and number three relatedness.",
         "Needs:\n1. Competence\n2. Autonomy\n3. Relatedness"),
        // A quoted command is the word being talked about, in every rule.
        ("The phrase quote new line unquote means a break.", "The phrase \"new line\" means a break."),
        ("Remember, quote, new line, unquote, is the command.", "Remember, \"new line\" is the command."),
        ("The word quote colon unquote is confusing.", "The word \"colon\" is confusing."),
        ("The word quote slash unquote means division.", "The word \"slash\" means division."),
        ("Type \"new line\" to break it.", "Type \"new line\" to break it."),
        ("\"bullet\" no longer works.", "\"bullet\" no longer works."),
        ("She said, quote, new line please, unquote.", "She said, \"new line please.\""),
        ("He said \"bullet lists\" and \"bullet items\" are the same", "He said \"bullet lists\" and \"bullet items\" are the same"),
        ("Type \"this message is longer than forty characters\" then \"new line\" here.",
         "Type \"this message is longer than forty characters\" then \"new line\" here."),
        ("Keep \u{E010}0\u{E011} and \"slash\".", "Keep \u{E010}0\u{E011} and \"slash\"."),
        ("`std` double colon `vector`", "`std`::`vector`"),
        // A quoted path is still a path.
        ("Open quote home slash developer unquote.", "\"~/Developer\"."),
    ])
    func types(_ said: String, _ typed: String) {
        #expect(Config().transcript(said).text == typed)
    }
}
