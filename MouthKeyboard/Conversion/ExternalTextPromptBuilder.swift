import Foundation

enum ExternalTextPromptBuilder {
    private struct ComposedSingleSourceRequestShape {
        var appliesLanguageCleanup = false
        var appliesToneSoftening = false
        var appliesProfessionalRewrite = false
        var appliesShorterDirect = false
        var format: FormatInstruction?

        var hasSpecificRules: Bool {
            appliesLanguageCleanup ||
                appliesToneSoftening ||
                appliesProfessionalRewrite ||
                appliesShorterDirect ||
                format != nil
        }
    }

    private enum FormatInstruction {
        case bulletList(requestedCount: Int?)
        case actionItemList
        case slackUpdate
        case oneSentence
    }

    private enum FormatRuleKind {
        case bulletList
        case actionItemList
        case slackUpdate
        case oneSentence
    }

    private struct PhraseMatch {
        let startOffset: Int
        let matchLength: Int
    }

    private struct FormatRuleMatch {
        let kind: FormatRuleKind
        let phraseMatch: PhraseMatch
        let tieBreakPriority: Int
    }

    private struct BulletCountMatch {
        let count: Int
        let phraseMatch: PhraseMatch
    }

    private static let toneSofteningPhrases = [
        "really mean",
        "mean",
        "a lot nicer",
        "nicer",
        "kinder",
        "more polite",
        "polite",
        "less harsh",
        "less aggressive",
        "less rude",
        "gentler",
        "more gentle",
        "softer",
        "friendlier",
        "diplomatic",
        "more diplomatic",
    ]

    private static let languageCleanupPhrases = [
        "fix english",
        "check english",
        "clean english",
        "improve english",
        "correct english",
        "better english",
        "fix grammar",
        "check grammar",
        "fix the grammar",
        "check the grammar",
        "clean grammar",
        "improve grammar",
        "correct grammar",
        "improve the grammar",
        "correct the grammar",
        "better grammar",
        "grammar check",
        "fix wording",
        "check wording",
        "fix the wording",
        "check the wording",
        "clean wording",
        "improve wording",
        "correct wording",
        "improve the wording",
        "correct the wording",
        "better wording",
        "polish wording",
        "fix writing",
        "check writing",
        "fix the writing",
        "check the writing",
        "clean writing",
        "improve writing",
        "correct writing",
        "improve the writing",
        "correct the writing",
        "better writing",
        "polish writing",
        "fix phrasing",
        "check phrasing",
        "fix the phrasing",
        "check the phrasing",
        "clean phrasing",
        "improve phrasing",
        "correct phrasing",
        "improve the phrasing",
        "correct the phrasing",
        "better phrasing",
        "fix sentences",
        "check sentences",
        "fix the sentences",
        "check the sentences",
        "clean sentences",
        "improve sentences",
        "correct sentences",
        "improve the sentences",
        "correct the sentences",
        "better sentences",
        "fix spelling",
        "check spelling",
        "fix the spelling",
        "check the spelling",
        "correct spelling",
        "correct the spelling",
        "better spelling",
        "spelling check",
        "fix punctuation",
        "check punctuation",
        "fix the punctuation",
        "check the punctuation",
        "correct punctuation",
        "correct the punctuation",
        "fix typos",
        "check typos",
        "fix the typos",
        "correct typos",
        "remove typos",
        "spell check",
        "proofread",
        "proof read",
        "copy edit",
        "copyedit",
        "make this make sense",
        "make sense",
        "read better",
        "reads better",
        "sound better",
        "sounds better",
    ]

    private static let actionItemPhrases = [
        "action-item",
        "action-items",
        "action item",
        "action items",
        "todo list",
        "to-do list",
        "to do list",
        "task list",
        "checklist",
    ]

    private static let bulletListPhrases = [
        "bullet",
        "bullets",
        "bulleted",
    ]

    private static let slackUpdatePhrases = [
        "slack",
    ]

    private static let oneSentencePhrases = [
        "one sentence",
        "single sentence",
        "one direct sentence",
        "like a sentence",
    ]

    private static let shorterDirectPhrases = [
        "short",
        "brief",
        "tighten",
        "more direct",
        "shorter",
        "concise",
        "condense",
        "to the point",
        "succinct",
    ]

    private static let professionalRewritePhrases = [
        "professional",
        "polished",
        "formal",
        "businesslike",
    ]

    /// Builds the body for an assistant request. Every captured source that has
    /// text is included in its own labelled section after the spoken request, and
    /// the model decides which (if any) the request refers to. With no source
    /// available the body is just the request (see `buildDirectBody`).
    static func buildBody(
        dictatedContent: String,
        selectedText: String?,
        clipboardText: String?,
        lastTranscription: String? = nil
    ) -> String {
        let trimmedDictation = normalizedText(dictatedContent) ?? ""

        let sections: [(label: String, content: String)] = [
            (selectedTextLabel, normalizedText(selectedText)),
            (clipboardTextLabel, normalizedText(clipboardText)),
            (previousDictationLabel, normalizedText(lastTranscription)),
        ].compactMap { label, content in
            content.map { (label, $0) }
        }

        guard !sections.isEmpty else {
            return buildDirectBody(dictatedContent: trimmedDictation)
        }

        var promptComponents: [String] = []
        if !trimmedDictation.isEmpty {
            promptComponents.append("User request:\n\(trimmedDictation)")
        }
        promptComponents.append(sourceUsageInstruction(includedLabels: sections.map(\.label)))
        promptComponents.append(contentsOf: sections.map { "\($0.label):\n\($0.content)" })

        return promptComponents.joined(separator: "\n\n")
    }

    static let selectedTextLabel = "Selected text"
    static let clipboardTextLabel = "Copied text (clipboard)"
    static let previousDictationLabel = "Previous dictation"

    /// Builds the body for a direct assistant request that references no external
    /// context. The dictation is the request itself, so format/tone keywords shape
    /// the produced output rather than transforming provided source text. Returns the
    /// dictation unchanged when no shaping keywords are present.
    static func buildDirectBody(dictatedContent: String) -> String {
        let trimmedDictation = normalizedText(dictatedContent) ?? ""
        guard !trimmedDictation.isEmpty else { return trimmedDictation }

        let shape = composedSingleSourceRequestShape(for: trimmedDictation)
        guard shape.hasSpecificRules else {
            return trimmedDictation
        }

        return "\(trimmedDictation)\n\n\(directRequestInstruction(for: shape))"
    }

    private static func directRequestInstruction(
        for shape: ComposedSingleSourceRequestShape
    ) -> String {
        var lines: [String] = []

        if shape.appliesLanguageCleanup {
            lines.append("Use correct grammar, spelling, and punctuation.")
        }

        if shape.appliesToneSoftening {
            lines.append("Keep the tone kind and professional.")
        }

        if shape.appliesProfessionalRewrite {
            lines.append("Make the result professional and polished.")
        }

        if shape.appliesShorterDirect {
            lines.append("Keep the result short and direct, cutting filler and redundancy.")
        }

        if let formatInstruction = shape.format {
            lines.append(contentsOf: directFormatInstructionLines(for: formatInstruction))
        }

        lines.append(
            "Preserve concrete facts and constraints from the request, including the recipient or audience, topic, event, names, dates, and requested tone."
        )
        lines.append(directFinalOutputInstruction(for: shape))

        return lines.joined(separator: "\n")
    }

    private static func directFormatInstructionLines(
        for formatInstruction: FormatInstruction
    ) -> [String] {
        switch formatInstruction {
        case .bulletList(let requestedCount):
            if let requestedCount {
                return ["Format the result as \(requestedCount) short bullet points."]
            }
            return ["Format the result as a concise bullet list."]
        case .actionItemList:
            return [
                "Format the result as a clean action-item list.",
                "Every line should begin with a clear imperative action verb.",
                "Only include actions that are still open or need follow-up.",
                "Do not include completed, resolved, cleared, already-done, informational, or explicitly excluded items as action items.",
            ]
        case .slackUpdate:
            return ["Write it as a short, professional Slack-ready update."]
        case .oneSentence:
            return ["Respond in exactly one sentence."]
        }
    }

    private static func directFinalOutputInstruction(
        for shape: ComposedSingleSourceRequestShape
    ) -> String {
        switch shape.format {
        case .bulletList:
            return "Return only the bullet list."
        case .actionItemList:
            return "Return only the final list."
        case .slackUpdate:
            return "Return only the Slack message."
        case .oneSentence:
            return "Return exactly one sentence."
        case nil:
            return "Return only the requested result."
        }
    }

    /// Grounding lines emitted whenever captured source text is included. The
    /// request reaches the model verbatim, so phrasing like "my clipboard" or
    /// "what's selected" would otherwise read as something the model must go
    /// access. These lines map every such mention to the included sections and
    /// forbid no-access disclaimers, independent of how the user phrased it.
    private static let capturedContextGroundingLines = [
        "The request may mention the clipboard, copied text, selected or highlighted text, the screen, or an earlier dictation. All of that text was already captured and is included in full below.",
        "Never say you cannot access, see, read, or open the clipboard, selection, screen, or audio, and never ask the user to paste or provide the text. Everything needed is already provided below.",
    ]

    /// Instructions placed between the request and the source sections. The
    /// model, not the app, decides which sources the request refers to.
    private static func sourceUsageInstruction(includedLabels: [String]) -> String {
        var lines = [
            "The app captured the text sections listed at the end of this message (\(includedLabels.joined(separator: ", "))). They are context, not part of the request.",
            "Use a section only when the request refers to it or clearly needs it. Ignore every other section entirely: never mention, summarize, or quote a section the request does not need.",
            "If the request is to write something new, ignore all of the sections.",
            "If the request refers to text that is not among the included sections, say plainly that it wasn't captured instead of inventing it.",
        ]
        lines.append(contentsOf: capturedContextGroundingLines)
        lines.append("Apply the request directly to the text it refers to. Preserve concrete facts unless the user asks to change them.")
        lines.append("Return only the requested result, with no preamble, labels, or commentary about the sections.")
        return lines.joined(separator: "\n")
    }

    private static func composedSingleSourceRequestShape(
        for dictatedContent: String
    ) -> ComposedSingleSourceRequestShape {
        let normalizedDictation = dictatedContent.lowercased()
        var shape = ComposedSingleSourceRequestShape()

        shape.appliesLanguageCleanup = containsAnyPhrase(
            in: normalizedDictation,
            phrases: languageCleanupPhrases
        )
        shape.appliesToneSoftening = containsAnyPhrase(
            in: normalizedDictation,
            phrases: toneSofteningPhrases
        )
        shape.appliesProfessionalRewrite = containsAnyPhrase(
            in: normalizedDictation,
            phrases: professionalRewritePhrases
        )
        shape.appliesShorterDirect = containsAnyPhrase(
            in: normalizedDictation,
            phrases: shorterDirectPhrases
        )
        shape.format = resolvedFormatInstruction(in: normalizedDictation)

        return shape
    }

    private static func requestedBulletCount(in dictatedContent: String) -> Int? {
        let explicitCounts: [(Int, String)] = [
            (2, "(?:2|two)\\b[\\w\\s]{0,24}\\bbullets?"),
            (3, "(?:3|three)\\b[\\w\\s]{0,24}\\bbullets?"),
            (4, "(?:4|four)\\b[\\w\\s]{0,24}\\bbullets?"),
            (5, "(?:5|five)\\b[\\w\\s]{0,24}\\bbullets?"),
        ]

        let matches = explicitCounts.compactMap { count, pattern in
            phraseMatches(
                in: dictatedContent,
                regexPattern: pattern
            ).map { BulletCountMatch(count: count, phraseMatch: $0) }
        }.flatMap { $0 }

        guard let winner = matches.max(by: { lhs, rhs in
            if lhs.phraseMatch.startOffset != rhs.phraseMatch.startOffset {
                return lhs.phraseMatch.startOffset < rhs.phraseMatch.startOffset
            }

            return lhs.phraseMatch.matchLength < rhs.phraseMatch.matchLength
        }) else {
            return nil
        }

        return winner.count
    }

    private static func resolvedFormatInstruction(in dictatedContent: String) -> FormatInstruction? {
        let formatMatches: [FormatRuleMatch] = [
            formatRuleMatches(
                kind: .actionItemList,
                phrases: actionItemPhrases,
                tieBreakPriority: 0,
                in: dictatedContent
            ),
            formatRuleMatches(
                kind: .bulletList,
                phrases: bulletListPhrases,
                tieBreakPriority: 1,
                in: dictatedContent
            ),
            formatRuleMatches(
                kind: .slackUpdate,
                phrases: slackUpdatePhrases,
                tieBreakPriority: 2,
                in: dictatedContent
            ),
            formatRuleMatches(
                kind: .oneSentence,
                phrases: oneSentencePhrases,
                tieBreakPriority: 3,
                in: dictatedContent
            ),
        ].flatMap { $0 }

        guard let winningMatch = formatMatches.max(by: { lhs, rhs in
            if lhs.phraseMatch.startOffset != rhs.phraseMatch.startOffset {
                return lhs.phraseMatch.startOffset < rhs.phraseMatch.startOffset
            }

            if lhs.phraseMatch.matchLength != rhs.phraseMatch.matchLength {
                return lhs.phraseMatch.matchLength < rhs.phraseMatch.matchLength
            }

            return lhs.tieBreakPriority > rhs.tieBreakPriority
        }) else {
            return nil
        }

        switch winningMatch.kind {
        case .bulletList:
            return .bulletList(requestedCount: requestedBulletCount(in: dictatedContent))
        case .actionItemList:
            return .actionItemList
        case .slackUpdate:
            return .slackUpdate
        case .oneSentence:
            return .oneSentence
        }
    }

    private static func formatRuleMatches(
        kind: FormatRuleKind,
        phrases: [String],
        tieBreakPriority: Int,
        in dictatedContent: String
    ) -> [FormatRuleMatch] {
        phrases
            .flatMap { phraseMatches(in: dictatedContent, phrase: $0) }
            .map {
                FormatRuleMatch(
                    kind: kind,
                    phraseMatch: $0,
                    tieBreakPriority: tieBreakPriority
                )
            }
    }

    private static func containsAnyPhrase(
        in dictatedContent: String,
        phrases: [String]
    ) -> Bool {
        phrases.contains { !phraseMatches(in: dictatedContent, phrase: $0).isEmpty }
    }

    private static func phraseMatches(
        in text: String,
        phrase: String
    ) -> [PhraseMatch] {
        guard !phrase.isEmpty else { return [] }

        let wordBoundaryPattern = "\\b\(NSRegularExpression.escapedPattern(for: phrase))\\b"
        return phraseMatches(in: text, regexPattern: wordBoundaryPattern)
    }

    private static func phraseMatches(
        in text: String,
        regexPattern: String
    ) -> [PhraseMatch] {
        guard let regex = try? NSRegularExpression(pattern: regexPattern) else {
            return []
        }

        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: fullRange).map {
            PhraseMatch(
                startOffset: $0.range.location,
                matchLength: $0.range.length
            )
        }
    }

    private static func normalizedText(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedText.isEmpty ? nil : trimmedText
    }
}
