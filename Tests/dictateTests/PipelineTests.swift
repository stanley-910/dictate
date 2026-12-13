import Testing
@testable import dictate

/// Whole-pipeline cases, where one rule's output meets the next rule.
struct PipelineTests {
    @Test(arguments: [
        ("Quote bullet unquote no longer works.", "\"bullet\" no longer works."),
        ("Also, quote, bullet, unquote, no longer works.", "Also, \"bullet\" no longer works."),
        ("Bullet red, bullet green.", "- Red\n- Green"),
    ])
    func types(_ said: String, _ typed: String) {
        #expect(Config().transcript(said).text == typed)
    }
}
