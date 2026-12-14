import AppKit
import Foundation

// MARK: - Rewrite prompt body building

extension ActivationStore {
    private func normalizedExternalText(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedText.isEmpty ? nil : trimmedText
    }

    struct ExternalTextInputs {
        let selectedText: String?
        let clipboardText: String?
        let lastTranscription: String?

        var hasAvailableSource: Bool {
            selectedText != nil || clipboardText != nil || lastTranscription != nil
        }
    }

    func validatedExternalTextInputs(
        selectedText: String?,
        clipboardText: String?,
        lastTranscription: String?
    ) -> ExternalTextInputs {
        // Sources are normalized but never dropped for size: dropping one would leave
        // a context-free prompt, and the model would hallucinate "I cannot access
        // your clipboard." Empty sources become nil so they get no section.
        ExternalTextInputs(
            selectedText: normalizedExternalText(selectedText),
            clipboardText: normalizedExternalText(clipboardText),
            lastTranscription: normalizedExternalText(lastTranscription)
        )
    }

    /// One prompt for the single assistant call: the request plus every available
    /// captured source, each in its own labelled section.
    func buildRewritePromptBody(
        dictatedContent: String,
        inputs: ExternalTextInputs
    ) -> (body: String, externalTextInjected: Bool) {
        let body = ExternalTextPromptBuilder.buildBody(
            dictatedContent: dictatedContent,
            selectedText: inputs.selectedText,
            clipboardText: inputs.clipboardText,
            lastTranscription: inputs.lastTranscription
        )
        return (body, inputs.hasAvailableSource)
    }
}
