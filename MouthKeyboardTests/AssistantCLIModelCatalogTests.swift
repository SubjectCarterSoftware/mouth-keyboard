import XCTest
@testable import MouthKeyboard

final class AssistantCLIModelCatalogTests: XCTestCase {
    private let codexJSON = """
    {
      "models": [
        {
          "slug": "gpt-6-big",
          "display_name": "GPT-6 Big",
          "description": "Most capable, slower.",
          "visibility": "list",
          "priority": 2,
          "default_reasoning_level": "medium",
          "supported_reasoning_levels": [{"effort": "medium"}, {"effort": "high"}]
        },
        {
          "slug": "gpt-6-luna",
          "display_name": "GPT-6 Luna",
          "description": "Fast and cheap for everyday tasks.",
          "visibility": "list",
          "priority": 1,
          "default_reasoning_level": "low",
          "supported_reasoning_levels": [{"effort": "low"}, {"effort": "medium"}]
        },
        {
          "slug": "gpt-5-old-fast",
          "display_name": "GPT-5 Old",
          "description": "Fast but old.",
          "visibility": "list",
          "priority": 9,
          "supported_reasoning_levels": [{"effort": "low"}]
        },
        {
          "slug": "internal-hidden",
          "description": "fast hidden",
          "visibility": "hide",
          "priority": 0
        }
      ]
    }
    """

    func testCodexCatalogShowsOnlyListedModelsOrderedByPriority() throws {
        let catalog = try AssistantCLIModelCatalogParser.parseCodex(codexJSON)
        XCTAssertEqual(catalog.models.map(\.id), ["gpt-6-luna", "gpt-6-big", "gpt-5-old-fast"])
        XCTAssertEqual(catalog.models.first?.displayName, "GPT-6 Luna")
        XCTAssertEqual(catalog.models.first?.supportedEfforts, ["low", "medium"])
    }

    func testCodexDefaultIsNewestFastModel() throws {
        let catalog = try AssistantCLIModelCatalogParser.parseCodex(codexJSON)
        XCTAssertEqual(catalog.defaultModelID, "gpt-6-luna")
        XCTAssertEqual(catalog.defaultEffort(for: .codex, modelID: "gpt-6-luna"), "low")
    }

    func testCodexDefaultFallsBackToLastListedWhenNothingIsFast() throws {
        let json = """
        {"models": [
          {"slug": "a", "description": "big", "visibility": "list", "priority": 1},
          {"slug": "b", "description": "bigger", "visibility": "list", "priority": 2}
        ]}
        """
        let catalog = try AssistantCLIModelCatalogParser.parseCodex(json)
        XCTAssertEqual(catalog.defaultModelID, "b")
    }

    func testCodexEffortLevelsComeFromTheSelectedModel() throws {
        let catalog = try AssistantCLIModelCatalogParser.parseCodex(codexJSON)
        XCTAssertEqual(catalog.effortLevels(for: .codex, modelID: "gpt-6-big"), ["medium", "high"])
        XCTAssertEqual(catalog.defaultEffort(for: .codex, modelID: "gpt-6-big"), "medium")
        // Blank model means the default model's levels; unknown models fall back to generic levels.
        XCTAssertEqual(catalog.effortLevels(for: .codex, modelID: ""), ["low", "medium"])
        XCTAssertEqual(catalog.effortLevels(for: .codex, modelID: "custom-id"), AssistantCLI.codex.staticEffortLevels)
    }

    func testCodexParserToleratesNoiseAroundJSONAndRejectsGarbage() throws {
        let noisy = "warning: something\n" + codexJSON + "\n"
        XCTAssertEqual(try AssistantCLIModelCatalogParser.parseCodex(noisy).models.count, 3)
        XCTAssertThrowsError(try AssistantCLIModelCatalogParser.parseCodex("no json here"))
        XCTAssertThrowsError(try AssistantCLIModelCatalogParser.parseCodex("{\"other\": 1}"))
    }

    func testAntigravityParserReadsTabSeparatedLinesAndSkipsStatusLine() {
        let output = """
        Fetching available models...
        gemini-4-neon-low\tGemini 4 Neon (Low)
        claude-sonnet-5-5-medium\tClaude Sonnet 5.5 (Medium)
        """
        let catalog = AssistantCLIModelCatalogParser.parseAntigravity(output)
        XCTAssertEqual(catalog.models.map(\.id), ["gemini-4-neon-low", "claude-sonnet-5-5-medium"])
        XCTAssertEqual(catalog.models.last?.displayName, "Claude Sonnet 5.5 (Medium)")
        XCTAssertNil(catalog.defaultModelID, "agy's list doesn't say which model is smallest")
    }

    func testAntigravityAndClaudeOfferTheirStaticEffortLists() {
        let agy = AssistantCLIModelCatalog(models: [], defaultModelID: nil)
        XCTAssertEqual(agy.effortLevels(for: .antigravity, modelID: "x"), ["none", "low", "medium", "high", "xhigh", "max"])
        XCTAssertEqual(agy.defaultEffort(for: .antigravity, modelID: "x"), "low")
        XCTAssertEqual(
            AssistantCLIModelCatalogParser.claudeCatalog.effortLevels(for: .claudeCode, modelID: "haiku"),
            ["low", "medium", "high", "xhigh", "max"]
        )
    }

    func testClaudeCatalogUsesStableAliasesWithHaikuDefault() {
        let catalog = AssistantCLIModelCatalogParser.claudeCatalog
        XCTAssertEqual(catalog.models.map(\.id), ["haiku", "sonnet", "opus", "fable"])
        XCTAssertEqual(catalog.defaultModelID, "haiku")
    }

    func testCacheRoundTripsPerCLI() throws {
        let suite = "AssistantCLIModelCatalogTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = AssistantCLIModelCatalogCache(defaults: defaults)

        XCTAssertNil(cache.load(.codex))
        let catalog = try AssistantCLIModelCatalogParser.parseCodex(codexJSON)
        cache.save(catalog, for: .codex)
        XCTAssertEqual(cache.load(.codex), catalog)
        XCTAssertNil(cache.load(.antigravity))
    }
}
