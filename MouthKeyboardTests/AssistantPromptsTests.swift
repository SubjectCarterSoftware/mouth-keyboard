import XCTest
@testable import MouthKeyboard

final class AssistantPromptsTests: XCTestCase {
    func testResolveAssistantSystemPromptSubstitutesAssistantNamePlaceholder() {
        let resolved = AssistantPrompts.resolveAssistantSystemPrompt(
            promptTemplate: AssistantPrompts.defaultAssistantSystemPromptTemplate,
            assistantName: "Ava"
        )

        XCTAssertTrue(resolved.contains("You are Ava"))
        XCTAssertFalse(resolved.contains(AssistantPrompts.assistantNamePlaceholder))
    }

    func testBlankAssistantPromptTemplateFallsBackToAssistantDefault() {
        let resolved = AssistantPrompts.resolveAssistantSystemPrompt(
            promptTemplate: "   ",
            assistantName: "Ava"
        )

        XCTAssertEqual(
            resolved,
            AssistantPrompts.resolveAssistantSystemPrompt(
                promptTemplate: AssistantPrompts.defaultAssistantSystemPromptTemplate,
                assistantName: "Ava"
            )
        )
    }

    func testSanitizeGeneratedOutputExtractsQuotedArtifactAfterMetaPreamble() {
        let output = """
        Sure, here is a draft message you can send to Caroline:

        "Hi Caroline, just wanted to drop a quick note. I'm a bit stuck on how to handle this customer."
        """

        XCTAssertEqual(
            AssistantPrompts.sanitizeGeneratedOutput(output),
            "Hi Caroline, just wanted to drop a quick note. I'm a bit stuck on how to handle this customer."
        )
    }

    func testSanitizeGeneratedOutputStripsSimpleLeadingArtifactLabel() {
        let output = "Message: Hi Caroline, can you take a look at this when you have a minute?"

        XCTAssertEqual(
            AssistantPrompts.sanitizeGeneratedOutput(output),
            "Hi Caroline, can you take a look at this when you have a minute?"
        )
    }

    func testSanitizeGeneratedOutputLeavesStandaloneQuotedTextUntouched() {
        let output = "\"Keep the quotes exactly like this.\""

        XCTAssertEqual(
            AssistantPrompts.sanitizeGeneratedOutput(output),
            "\"Keep the quotes exactly like this.\""
        )
    }
}
