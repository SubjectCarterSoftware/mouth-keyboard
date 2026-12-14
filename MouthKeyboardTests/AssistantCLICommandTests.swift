import XCTest
@testable import MouthKeyboard

final class AssistantCLICommandTests: XCTestCase {
    private func command(
        _ cli: AssistantCLI,
        model: String = "",
        effort: String = "",
        access: AssistantCLIAccess = .none,
        path: String? = "/bin/tool"
    ) -> String {
        let config = AssistantCLIConfig(cli: cli, model: model, effort: effort, access: access)
        return AssistantCLICommandBuilder.command(for: config, executablePath: path)
    }

    // MARK: - Claude Code

    private let claudeBase =
        "'/bin/tool' -p --system-prompt 'Follow the instructions in the user message exactly. Output only the requested text.' --no-session-persistence --strict-mcp-config --setting-sources ''"

    func testClaudeAccessLevelsWithBlankModelAndEffort() {
        XCTAssertEqual(command(.claudeCode, access: .none), "\(claudeBase) --tools ''")
        XCTAssertEqual(command(.claudeCode, access: .readOnly), "\(claudeBase) --tools Read,Grep,Glob")
        XCTAssertEqual(command(.claudeCode, access: .full), "\(claudeBase) --dangerously-skip-permissions")
    }

    func testClaudeIncludesModelAndEffortWhenSet() {
        XCTAssertEqual(
            command(.claudeCode, model: "haiku", effort: "low", access: .none),
            "\(claudeBase) --model haiku --effort low --tools ''"
        )
        XCTAssertEqual(
            command(.claudeCode, model: "opus", effort: "", access: .full),
            "\(claudeBase) --model opus --dangerously-skip-permissions"
        )
        XCTAssertEqual(
            command(.claudeCode, model: "", effort: "max", access: .readOnly),
            "\(claudeBase) --effort max --tools Read,Grep,Glob"
        )
    }

    // MARK: - Codex

    private let codexBase = "'/bin/tool' exec --ignore-user-config --skip-git-repo-check --ephemeral"

    func testCodexAccessLevelsWithBlankModelAndEffort() {
        XCTAssertEqual(command(.codex, access: .none), "\(codexBase) --sandbox read-only -")
        XCTAssertEqual(command(.codex, access: .readOnly), "\(codexBase) --sandbox read-only -")
        XCTAssertEqual(
            command(.codex, access: .full),
            "\(codexBase) --dangerously-bypass-approvals-and-sandbox -"
        )
    }

    func testCodexIncludesModelAndEffortWhenSet() {
        XCTAssertEqual(
            command(.codex, model: "gpt-6-luna", effort: "low"),
            "\(codexBase) -m gpt-6-luna -c model_reasoning_effort=low --sandbox read-only -"
        )
        XCTAssertEqual(
            command(.codex, model: "gpt-6-luna", effort: "", access: .full),
            "\(codexBase) -m gpt-6-luna --dangerously-bypass-approvals-and-sandbox -"
        )
        XCTAssertEqual(
            command(.codex, model: "", effort: "high"),
            "\(codexBase) -c model_reasoning_effort=high --sandbox read-only -"
        )
    }

    // MARK: - Antigravity

    private let agyBase = "'/bin/tool' --print-timeout 30s"

    func testAntigravityAccessLevelsWithBlankModelAndEffort() {
        XCTAssertEqual(command(.antigravity, access: .none), "\(agyBase) --mode plan --sandbox -p \"$(cat)\"")
        XCTAssertEqual(command(.antigravity, access: .readOnly), "\(agyBase) --mode plan --sandbox -p \"$(cat)\"")
        XCTAssertEqual(
            command(.antigravity, access: .full),
            "\(agyBase) --dangerously-skip-permissions -p \"$(cat)\""
        )
    }

    func testAntigravityIncludesModelAndEffortWhenSet() {
        XCTAssertEqual(
            command(.antigravity, model: "gemini-4-neon-low", effort: "low"),
            "\(agyBase) --model gemini-4-neon-low --effort low --mode plan --sandbox -p \"$(cat)\""
        )
        XCTAssertEqual(
            command(.antigravity, model: "", effort: "medium", access: .full),
            "\(agyBase) --effort medium --dangerously-skip-permissions -p \"$(cat)\""
        )
    }

    // MARK: - Paths, quoting, overrides

    func testMissingExecutablePathFallsBackToBareName() {
        XCTAssertTrue(command(.claudeCode, path: nil).hasPrefix("'claude' -p"))
        XCTAssertTrue(command(.codex, path: nil).hasPrefix("'codex' exec"))
        XCTAssertTrue(command(.antigravity, path: nil).hasPrefix("'agy' --print-timeout"))
    }

    func testPathAndModelWithSpecialCharactersAreQuoted() {
        let config = AssistantCLIConfig(cli: .codex, model: "my model; rm -rf /", effort: "", access: .none)
        let built = AssistantCLICommandBuilder.command(for: config, executablePath: "/Users/o'brien/bin/codex")
        XCTAssertTrue(built.hasPrefix("'/Users/o'\\''brien/bin/codex' exec"))
        XCTAssertTrue(built.contains("-m 'my model; rm -rf /'"))
    }

    func testCustomCommandIsUsedVerbatimWhenSet() {
        var config = AssistantCLIConfig(cli: .claudeCode)
        let generated = AssistantCLICommandBuilder.effectiveCommand(for: config, executablePath: "/bin/claude")
        XCTAssertTrue(generated.hasPrefix("'/bin/claude' -p"))

        config.customCommand = "  my-wrapper --flag \"$(cat)\"  "
        XCTAssertEqual(
            AssistantCLICommandBuilder.effectiveCommand(for: config, executablePath: "/bin/claude"),
            "  my-wrapper --flag \"$(cat)\"  "
        )

        config.customCommand = "   \n"
        XCTAssertEqual(
            AssistantCLICommandBuilder.effectiveCommand(for: config, executablePath: "/bin/claude"),
            generated,
            "A blank custom command falls back to the generated one"
        )
    }

    func testStandardInputIsInstructionsBlankLineThenText() {
        XCTAssertEqual(
            AssistantCLICommandBuilder.standardInput(systemPrompt: "  Be brief.\n", prompt: "hello there"),
            "Be brief.\n\nhello there"
        )
        XCTAssertEqual(AssistantCLICommandBuilder.standardInput(systemPrompt: "", prompt: "hello"), "hello")
    }

    // MARK: - Config

    func testDefaultsPerCLI() {
        XCTAssertEqual(AssistantCLIConfig(cli: .claudeCode).model, "haiku")
        XCTAssertEqual(AssistantCLIConfig(cli: .claudeCode).effort, "low")
        XCTAssertEqual(AssistantCLIConfig(cli: .codex).model, "")
        XCTAssertEqual(AssistantCLIConfig(cli: .antigravity).model, "")
        XCTAssertEqual(AssistantCLIConfig(cli: .antigravity).access, .none)
        XCTAssertNil(AssistantCLIConfig(cli: .codex).customCommand)
    }

    func testDefaultConfigPicksFirstInstalledInOrder() {
        XCTAssertEqual(
            AssistantCLIConfig.defaultConfig(installed: { _ in true }).cli,
            .claudeCode
        )
        XCTAssertEqual(
            AssistantCLIConfig.defaultConfig(installed: { $0 != .claudeCode }).cli,
            .codex
        )
        XCTAssertEqual(
            AssistantCLIConfig.defaultConfig(installed: { $0 == .antigravity }).cli,
            .antigravity
        )
        XCTAssertEqual(
            AssistantCLIConfig.defaultConfig(installed: { _ in false }).cli,
            .claudeCode
        )
    }

    func testConfigRoundTripsThroughJSON() throws {
        let config = AssistantCLIConfig(
            cli: .codex,
            model: "gpt-6-luna",
            effort: "low",
            access: .readOnly,
            customCommand: "echo hi"
        )
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(AssistantCLIConfig.self, from: data), config)
    }

    func testEnvironmentPutsLoginPathFirstAndKeepsCommonDirectories() {
        let environment = AssistantCLIEnvironment.environment(
            loginPath: "/custom/bin:/usr/bin",
            base: ["PATH": "/usr/bin:/bin", "HOME": "/Users/test"],
            home: "/Users/test"
        )
        let entries = environment["PATH"]!.split(separator: ":").map(String.init)
        XCTAssertEqual(entries.first, "/custom/bin")
        XCTAssertEqual(entries.filter { $0 == "/usr/bin" }.count, 1)
        XCTAssertTrue(entries.contains("/opt/homebrew/bin"))
        XCTAssertTrue(entries.contains("/Users/test/.local/bin"))
        XCTAssertEqual(environment["HOME"], "/Users/test")
    }

    func testLocatorChecksCommonDirectoriesThenLoginShell() {
        final class LookupLog: @unchecked Sendable {
            private let lock = NSLock()
            private var names: [String] = []
            func record(_ name: String) { lock.lock(); names.append(name); lock.unlock() }
            var recorded: [String] { lock.lock(); defer { lock.unlock() }; return names }
        }
        let log = LookupLog()
        let locator = AssistantCLILocator(
            home: "/Users/test",
            isExecutable: { $0 == "/Users/test/.local/bin/agy" || $0 == "/somewhere/codex" },
            shellLookup: { name in
                log.record(name)
                return name == "codex" ? "/somewhere/codex" : nil
            }
        )
        XCTAssertEqual(locator.path(for: .antigravity), "/Users/test/.local/bin/agy")
        XCTAssertEqual(locator.path(for: .codex), "/somewhere/codex")
        XCTAssertNil(locator.path(for: .claudeCode))
        XCTAssertNil(locator.quickPath(for: .codex))
        XCTAssertEqual(log.recorded, ["codex", "claude"])
    }
}
