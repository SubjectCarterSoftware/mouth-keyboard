import XCTest
@testable import MouthKeyboard

private struct NoopRunner: AssistantCLIProcessRunning {
    func run(
        command: String,
        stdin: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> AssistantCLIProcessResult {
        AssistantCLIProcessResult(stdout: "", stderr: "", exitCode: 1, timedOut: false)
    }
}

private struct StubRewriter: Rewriting {
    let result: Result<String, Error>
    func generate(prompt: String, systemPrompt: String) async throws -> String {
        try result.get()
    }
}

@MainActor
final class AssistantCLISettingsViewModelTests: XCTestCase {
    private func makeViewModel(
        config: AssistantCLIConfig = AssistantCLIConfig(cli: .claudeCode),
        installed: Set<String> = ["/opt/homebrew/bin/claude", "/opt/homebrew/bin/codex"],
        rewriter: Result<String, Error> = .success("Clean text.")
    ) async -> (AssistantCLISettingsViewModel, ShellPreferences) {
        let suite = "AssistantCLISettingsViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let preferences = ShellPreferences(
            userDefaults: defaults,
            triggerProfileStore: TriggerProfileStore(
                storeURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
            ),
            initialTriggerProfile: TriggerProfile(activeProfile: .default, customPrimary: TriggerProfile.defaultCustomPrimary)
        )
        preferences.assistantCLIConfig = config
        let locator = AssistantCLILocator(
            home: "/Users/test",
            isExecutable: { installed.contains($0) },
            shellLookup: { _ in nil }
        )
        let viewModel = AssistantCLISettingsViewModel(
            preferences: preferences,
            locator: locator,
            loader: AssistantCLIModelCatalogLoader(
                runner: NoopRunner(),
                locator: locator,
                loginPath: { nil },
                workspace: { FileManager.default.temporaryDirectory }
            ),
            cache: AssistantCLIModelCatalogCache(defaults: defaults),
            makeService: { _ in StubRewriter(result: rewriter) }
        )
        await viewModel.refreshInstalled()
        return (viewModel, preferences)
    }

    func testCommandTextShowsGeneratedCommandUntilEdited() async {
        let (viewModel, preferences) = await makeViewModel()
        XCTAssertFalse(viewModel.isCommandEdited)
        XCTAssertTrue(viewModel.commandText.hasPrefix("'/opt/homebrew/bin/claude' -p"))

        // Changing settings live-updates the generated command.
        viewModel.setEffort("high")
        XCTAssertTrue(viewModel.commandText.contains("--effort high"))

        viewModel.setCommandText("my-wrapper")
        XCTAssertTrue(viewModel.isCommandEdited)
        XCTAssertEqual(preferences.assistantCLIConfig.customCommand, "my-wrapper")

        // Edited text is not overwritten by changing the other settings.
        viewModel.setEffort("max")
        viewModel.setAccess(.full)
        XCTAssertEqual(viewModel.commandText, "my-wrapper")

        viewModel.resetCommand()
        XCTAssertFalse(viewModel.isCommandEdited)
        XCTAssertTrue(viewModel.commandText.contains("--effort max"))
        XCTAssertTrue(viewModel.commandText.contains("--dangerously-skip-permissions"))
    }

    func testTypingTheGeneratedCommandBackClearsTheEdit() async {
        let (viewModel, _) = await makeViewModel()
        let generated = viewModel.generatedCommand
        viewModel.setCommandText(generated + " --extra")
        XCTAssertTrue(viewModel.isCommandEdited)
        viewModel.setCommandText(generated)
        XCTAssertFalse(viewModel.isCommandEdited)
    }

    func testSelectingAnotherInstalledCLIResetsModelAndEffortButKeepsAccess() async {
        let (viewModel, preferences) = await makeViewModel(
            config: AssistantCLIConfig(cli: .claudeCode, model: "opus", effort: "max", access: .readOnly)
        )
        viewModel.selectCLI(.codex)
        XCTAssertEqual(preferences.assistantCLIConfig.cli, .codex)
        XCTAssertEqual(preferences.assistantCLIConfig.model, "")
        XCTAssertEqual(preferences.assistantCLIConfig.effort, "low")
        XCTAssertEqual(preferences.assistantCLIConfig.access, .readOnly)
    }

    func testNotInstalledCLICannotBeSelected() async {
        let (viewModel, preferences) = await makeViewModel()
        XCTAssertFalse(viewModel.isInstalled(.antigravity))
        viewModel.selectCLI(.antigravity)
        XCTAssertEqual(preferences.assistantCLIConfig.cli, .claudeCode)
    }

    func testNoAccessNoteOnlyForCLIsWithoutATextOnlyMode() async {
        let (viewModel, _) = await makeViewModel()
        XCTAssertNil(viewModel.accessNote)
        viewModel.selectCLI(.codex)
        XCTAssertNotNil(viewModel.accessNote)
    }

    func testSelectingCustomModelKeepsTheFieldVisibleAndStoresTypedID() async {
        let (viewModel, preferences) = await makeViewModel()
        viewModel.selectModel(tag: AssistantCLISettingsViewModel.customModelTag)
        XCTAssertTrue(viewModel.isCustomModelSelected)
        viewModel.setModel("my-model-id")
        XCTAssertEqual(preferences.assistantCLIConfig.model, "my-model-id")
        XCTAssertTrue(viewModel.commandText.contains("--model my-model-id"))
    }

    func testTestButtonReportsResultAndElapsedTime() async {
        let (viewModel, _) = await makeViewModel()
        viewModel.runTest()
        for _ in 0..<100 where viewModel.testState == .running {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard case .success(let text, let seconds) = viewModel.testState else {
            return XCTFail("expected success, got \(viewModel.testState)")
        }
        XCTAssertEqual(text, "Clean text.")
        XCTAssertGreaterThanOrEqual(seconds, 0)
    }

    func testTestButtonReportsErrors() async {
        let (viewModel, _) = await makeViewModel(rewriter: .failure(RewriteError.cliNotSignedIn(.claudeCode)))
        viewModel.runTest()
        for _ in 0..<100 where viewModel.testState == .running {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(
            viewModel.testState,
            .failure(RewriteError.cliNotSignedIn(.claudeCode).errorDescription!)
        )
    }
}
