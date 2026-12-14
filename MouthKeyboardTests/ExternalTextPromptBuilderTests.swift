import XCTest
@testable import MouthKeyboard

final class ExternalTextPromptBuilderTests: XCTestCase {

    // MARK: - Source sections

    func testAllSourcesAreIncludedInLabelledSectionsAfterTheRequest() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "Buddy, compare what I highlighted with what I copied",
            selectedText: "Launch stays on Friday.",
            clipboardText: "Launch moved to Monday.",
            lastTranscription: "We should confirm the date."
        )

        XCTAssertTrue(body.hasPrefix("User request:\nBuddy, compare what I highlighted with what I copied\n\n"))
        XCTAssertTrue(body.hasSuffix(
            """
            Selected text:
            Launch stays on Friday.

            Copied text (clipboard):
            Launch moved to Monday.

            Previous dictation:
            We should confirm the date.
            """
        ))
    }

    func testUnavailableAndEmptySourcesGetNoSection() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "Buddy, tighten this",
            selectedText: nil,
            clipboardText: "  \n ",
            lastTranscription: "We should confirm the date."
        )

        XCTAssertTrue(body.contains("Previous dictation:\nWe should confirm the date."))
        XCTAssertFalse(body.contains("Selected text:"))
        XCTAssertFalse(body.contains("Copied text (clipboard):"))
    }

    func testSourceTextIsPassedVerbatimWithoutQuoteEscaping() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "Buddy, fix this",
            selectedText: "She said \"hello\" twice.",
            clipboardText: nil
        )

        XCTAssertTrue(body.contains("Selected text:\nShe said \"hello\" twice."))
        XCTAssertFalse(body.contains("\\\""))
    }

    func testNoSourcesProducesJustTheRequest() {
        let dictation = "Buddy, write an email to my boss about the schedule"
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: dictation,
            selectedText: nil,
            clipboardText: nil,
            lastTranscription: nil
        )

        XCTAssertEqual(body, dictation)
        XCTAssertFalse(body.contains("User request:"))
        XCTAssertFalse(body.contains("Selected text:"))
        XCTAssertFalse(body.contains("Copied text (clipboard):"))
        XCTAssertFalse(body.contains("Previous dictation:"))
    }

    func testNoSourcesStillAppliesDirectShapingForFormatKeywords() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "write a thank you note and give me three bullets",
            selectedText: nil,
            clipboardText: nil
        )

        XCTAssertTrue(body.contains("Format the result as 3 short bullet points."))
    }

    // MARK: - Instructions around the sources

    func testInstructionsLetTheModelDecideRelevance() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "Buddy, draft a thank-you note",
            selectedText: "Selected.",
            clipboardText: "Copied.",
            lastTranscription: "Earlier."
        )

        XCTAssertTrue(body.contains("(Selected text, Copied text (clipboard), Previous dictation)"))
        XCTAssertTrue(body.contains("Use a section only when the request refers to it or clearly needs it."))
        XCTAssertTrue(body.contains("never mention, summarize, or quote a section the request does not need."))
        XCTAssertTrue(body.contains("If the request is to write something new, ignore all of the sections."))
        XCTAssertTrue(body.contains("If the request refers to text that is not among the included sections, say plainly that it wasn't captured instead of inventing it."))
        XCTAssertTrue(body.contains("Return only the requested result, with no preamble, labels, or commentary about the sections."))
    }

    func testInstructionsListOnlyTheIncludedSections() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "Buddy, tighten this",
            selectedText: "Selected.",
            clipboardText: nil
        )

        XCTAssertTrue(body.contains("(Selected text)"))
        XCTAssertFalse(body.contains("Previous dictation"))
        XCTAssertFalse(body.contains("Copied text (clipboard)"))
    }

    func testNoSourceShapingKeywordsAreNotAppliedToProvidedText() {
        // Format and tone keywords used to be turned into app-side rewrite rules;
        // with sources present the model reads the spoken request itself.
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "turn my clipboard into a clean action-item list",
            selectedText: nil,
            clipboardText: "Finance cleared the export blocker."
        )

        XCTAssertTrue(body.contains("User request:\nturn my clipboard into a clean action-item list"))
        XCTAssertFalse(body.contains("Convert it into a clean action-item list."))
    }

    // MARK: - Captured-context grounding

    /// The raw request — including access-implying wording like "read my
    /// clipboard" — reaches the model verbatim. The grounding lines must always
    /// accompany included context so the model never claims it lacks access.
    func testAccessImpliedRequestStaysVerbatimAndCarriesGroundingLines() {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: "Buddy, read my clipboard and fix the grammar",
            selectedText: nil,
            clipboardText: "we shipped teh fix yesterday"
        )

        XCTAssertTrue(body.contains("User request:\nBuddy, read my clipboard and fix the grammar"))
        XCTAssertTrue(body.contains("All of that text was already captured and is included in full below."))
        XCTAssertTrue(body.contains("Never say you cannot access, see, read, or open the clipboard, selection, screen, or audio, and never ask the user to paste or provide the text."))
    }

    func testEverySourceCombinationCarriesGroundingLines() {
        let combinations: [(String?, String?, String?)] = [
            ("a", nil, nil), (nil, "b", nil), (nil, nil, "c"),
            ("a", "b", nil), ("a", nil, "c"), (nil, "b", "c"), ("a", "b", "c"),
        ]
        for (selected, clipboard, dictation) in combinations {
            let body = ExternalTextPromptBuilder.buildBody(
                dictatedContent: "Buddy, summarize it",
                selectedText: selected,
                clipboardText: clipboard,
                lastTranscription: dictation
            )
            XCTAssertTrue(
                body.contains("All of that text was already captured and is included in full below."),
                "\(String(describing: (selected, clipboard, dictation)))"
            )
        }
    }

    // MARK: - No-context direct shaping

    func testDirectBodyAppendsBulletShaping() {
        let body = ExternalTextPromptBuilder.buildDirectBody(
            dictatedContent: "write a thank you note and give me three bullets"
        )

        XCTAssertTrue(body.contains("write a thank you note"))
        XCTAssertTrue(body.contains("Format the result as 3 short bullet points."))
        XCTAssertTrue(body.contains("Return only the bullet list."))
    }

    func testDirectBodyAppendsProfessionalShaping() {
        let body = ExternalTextPromptBuilder.buildDirectBody(
            dictatedContent: "draft an email asking for an extension, keep it professional"
        )

        XCTAssertTrue(body.contains("Make the result professional and polished."))
    }

    func testDirectBodyAppendsShortShaping() {
        let body = ExternalTextPromptBuilder.buildDirectBody(
            dictatedContent: "write a short apology note for missing a customer meeting"
        )

        XCTAssertTrue(body.contains("Keep the result short and direct"))
        XCTAssertTrue(body.contains("Preserve concrete facts and constraints from the request"))
        XCTAssertTrue(body.contains("Return only the requested result."))
    }

    func testDirectBodyUnchangedWithoutShapingKeywords() {
        let dictation = "write an email to my boss about the schedule"
        let body = ExternalTextPromptBuilder.buildDirectBody(dictatedContent: dictation)

        XCTAssertEqual(body, dictation)
    }
}
