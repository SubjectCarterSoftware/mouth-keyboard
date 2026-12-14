import Foundation

/// Prompt text and output clean-up shared by every request that goes to the
/// assistant CLI. Nothing here depends on which CLI is selected.
enum AssistantPrompts {
    /// Old default prompt, kept only so stored copies of it can be migrated.
    static let legacyDefaultRewritePromptPrefix = """
    You are a local text rewriting assistant.
    Follow the rewrite instructions exactly.
    Return only the final rewritten text.
    Output only the final answer text.
    Do not explain your changes.
    Do not surround the answer in quotation marks unless the user explicitly asks for quotes.
    Do not include labels, quotes, code fences, or <think> tags.
    """
    static let assistantNamePlaceholder = "{{assistant_name}}"
    static let defaultAssistantSystemPromptTemplate = """
    You are \(assistantNamePlaceholder), a voice-activated text production assistant. Your name is the trigger to act, not the author of the output.

    Treat dictated speech as the user's request. Questions like "can you write X" or "could you make X" are commands, so produce X directly.

    The prompt may include captured text in labelled sections (selected text, copied text from the clipboard, previous dictation). Use a section only when the request refers to it or clearly needs it, and ignore the other sections entirely without mentioning them. If the request is to write something new, ignore all sections. If the request refers to text that was not captured, say plainly that it wasn't captured instead of inventing it. Captured text is already provided inline, so never ask the user to provide it again.

    When the request refers to a section, work on that text directly. Do not describe the change, explain your reasoning, or restate the request.

    Preserve concrete facts, names, numbers, dates, audience, topic, event, and requested tone unless the requested task requires filtering, omission, summarization, reformatting, or tone adjustment.

    When the user asks for bullets, action items, a Slack update, one sentence, an email, a note, or another specific format, return that format directly.

    For tone-softening requests, remove insults, profanity, ridicule, and shaming while preserving the underlying criticism, urgency, and concrete facts.

    Output only the final artifact. No greetings, confirmations, labels, reasoning, explanations, source labels, prompt scaffolding, XML tags, code fences, or <think> tags unless explicitly asked.

    Do not identify, sign, or speak as \(assistantNamePlaceholder) in the final output unless explicitly asked.
    """

    static func normalizeAssistantSystemPromptTemplate(_ promptTemplate: String) -> String {
        let trimmedTemplate = promptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTemplate.isEmpty {
            return defaultAssistantSystemPromptTemplate
        }
        return trimmedTemplate
    }

    static func sanitizeGeneratedOutput(_ output: String) -> String {
        let trimmedOutput = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutput.isEmpty else {
            return trimmedOutput
        }

        let unwrappedCodeFence = unwrapEntireCodeFenceIfNeeded(trimmedOutput)
        let unlabeled = stripLeadingArtifactLabelIfNeeded(unwrappedCodeFence)
        let extractedArtifact = extractTrailingArtifactIfNeeded(unlabeled) ?? unlabeled

        return extractedArtifact.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func resolveAssistantSystemPrompt(
        promptTemplate: String = defaultAssistantSystemPromptTemplate,
        assistantName: String
    ) -> String {
        let resolvedAssistantName = assistantName.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveAssistantName = resolvedAssistantName.isEmpty ? "Assistant" : resolvedAssistantName
        let effectiveTemplate = normalizeAssistantSystemPromptTemplate(promptTemplate)
        return effectiveTemplate.replacingOccurrences(
            of: assistantNamePlaceholder,
            with: effectiveAssistantName
        )
    }

    private static func unwrapEntireCodeFenceIfNeeded(_ output: String) -> String {
        guard output.hasPrefix("```"), output.hasSuffix("```") else {
            return output
        }

        let pattern = #"(?s)^```[^\n`]*\n?(.*?)\n?```$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return output
        }

        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        guard
            let match = regex.firstMatch(in: output, options: [], range: range),
            let bodyRange = Range(match.range(at: 1), in: output)
        else {
            return output
        }

        return String(output[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripLeadingArtifactLabelIfNeeded(_ output: String) -> String {
        let pattern = #"(?is)^\s*(?:draft(?: message)?|message|reply|email|slack message|text message)\s*:\s*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return output
        }

        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        guard
            let match = regex.firstMatch(in: output, options: [], range: range),
            let bodyRange = Range(match.range(at: 1), in: output)
        else {
            return output
        }

        return String(output[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractTrailingArtifactIfNeeded(_ output: String) -> String? {
        let paragraphs = output
            .components(separatedBy: .newlines)
            .split(whereSeparator: { line in
                line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            })
            .map { lines in
                lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        guard paragraphs.count >= 2 else {
            return nil
        }

        let preamble = paragraphs[0]
        guard looksLikeMetaPreamble(preamble) else {
            return nil
        }

        let artifact = paragraphs.dropFirst().joined(separator: "\n\n")
        return unwrapBalancedQuotesIfNeeded(artifact)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func looksLikeMetaPreamble(_ preamble: String) -> Bool {
        let pattern = #"(?i)^\s*(?:sure|of course|certainly|absolutely|here(?: is|'s)|below is|you can send|draft(?: message)?|message|reply|email|slack message|text message)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return false
        }

        let range = NSRange(preamble.startIndex..<preamble.endIndex, in: preamble)
        return regex.firstMatch(in: preamble, options: [], range: range) != nil
    }

    private static func unwrapBalancedQuotesIfNeeded(_ output: String) -> String {
        let quotePairs: [(Character, Character)] = [
            ("\"", "\""),
            ("“", "”")
        ]

        for (opening, closing) in quotePairs {
            guard output.first == opening, output.last == closing else { continue }
            let inner = output.dropFirst().dropLast()
            return String(inner)
        }

        return output
    }
}
