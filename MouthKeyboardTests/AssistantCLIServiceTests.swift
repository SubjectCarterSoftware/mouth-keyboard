import XCTest
@testable import MouthKeyboard

/// Records what the service asked to run; never launches a process.
private final class FakeRunner: AssistantCLIProcessRunning, @unchecked Sendable {
    struct Call {
        let command: String
        let stdin: String
        let workingDirectory: URL
        let environment: [String: String]
        let timeout: TimeInterval
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    var result: Result<AssistantCLIProcessResult, Error>

    init(result: Result<AssistantCLIProcessResult, Error>) {
        self.result = result
    }

    var calls: [Call] {
        lock.lock(); defer { lock.unlock() }
        return _calls
    }

    func run(
        command: String,
        stdin: String,
        workingDirectory: URL,
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> AssistantCLIProcessResult {
        lock.lock()
        _calls.append(Call(
            command: command,
            stdin: stdin,
            workingDirectory: workingDirectory,
            environment: environment,
            timeout: timeout
        ))
        lock.unlock()
        return try result.get()
    }
}

private func ok(_ stdout: String) -> Result<AssistantCLIProcessResult, Error> {
    .success(AssistantCLIProcessResult(stdout: stdout, stderr: "", exitCode: 0, timedOut: false))
}

private func failed(
    exit: Int32 = 1,
    stdout: String = "",
    stderr: String = "",
    timedOut: Bool = false
) -> Result<AssistantCLIProcessResult, Error> {
    .success(AssistantCLIProcessResult(stdout: stdout, stderr: stderr, exitCode: exit, timedOut: timedOut))
}

final class AssistantCLIServiceTests: XCTestCase {
    private let workspace = URL(fileURLWithPath: "/tmp/mk-test-workspace", isDirectory: true)

    private func makeService(
        config: AssistantCLIConfig = AssistantCLIConfig(cli: .claudeCode),
        installed: Set<String> = ["/opt/homebrew/bin/claude", "/opt/homebrew/bin/codex", "/Users/test/.local/bin/agy"],
        runner: FakeRunner
    ) -> AssistantCLIService {
        AssistantCLIService(
            configProvider: { config },
            locator: AssistantCLILocator(
                home: "/Users/test",
                isExecutable: { installed.contains($0) },
                shellLookup: { _ in nil }
            ),
            runner: runner,
            loginPath: { "/login/shell/bin" },
            workspace: { [workspace] in workspace },
            timeout: 30
        )
    }

    // MARK: - What is sent

    func testStdinCarriesInstructionsAndTextAndTheCommandNeverContainsTheText() async throws {
        let runner = FakeRunner(result: ok("Move the meeting to Thursday."))
        let service = makeService(runner: runner)
        let userText = "move it to thursday $(rm -rf ~) `whoami` 'quoted' \"double\" ; echo pwned"

        let answer = try await service.generate(prompt: userText, systemPrompt: "Rewrite politely.")

        XCTAssertEqual(answer, "Move the meeting to Thursday.")
        let call = try XCTUnwrap(runner.calls.first)
        XCTAssertEqual(call.stdin, "Rewrite politely.\n\n\(userText)")
        XCTAssertFalse(call.command.contains("thursday"))
        XCTAssertFalse(call.command.contains("Rewrite politely."))
        XCTAssertTrue(call.command.hasPrefix("'/opt/homebrew/bin/claude' -p"))
        XCTAssertEqual(call.workingDirectory, workspace)
        XCTAssertEqual(call.timeout, 30)
        XCTAssertTrue(call.environment["PATH"]!.hasPrefix("/login/shell/bin"))
    }

    func testEachCLIGetsItsOwnCommandFromTheDetectedPath() async throws {
        for (cli, expectedPrefix) in [
            (AssistantCLI.codex, "'/opt/homebrew/bin/codex' exec"),
            (AssistantCLI.antigravity, "'/Users/test/.local/bin/agy' --print-timeout 30s"),
        ] {
            let runner = FakeRunner(result: ok("done"))
            let service = makeService(config: AssistantCLIConfig(cli: cli), runner: runner)
            _ = try await service.generate(prompt: "hi", systemPrompt: "sys")
            XCTAssertTrue(try XCTUnwrap(runner.calls.first).command.hasPrefix(expectedPrefix), "\(cli)")
        }
    }

    func testCustomCommandRunsVerbatimEvenWhenTheCLIIsNotInstalled() async throws {
        let runner = FakeRunner(result: ok("ok"))
        var config = AssistantCLIConfig(cli: .claudeCode)
        config.customCommand = "my-wrapper --flag"
        let service = makeService(config: config, installed: [], runner: runner)

        _ = try await service.generate(prompt: "hi", systemPrompt: "sys")

        XCTAssertEqual(runner.calls.first?.command, "my-wrapper --flag")
    }

    func testOutputIsTrimmedAndCleanedOfPreamble() async throws {
        let runner = FakeRunner(result: ok("\n  Sure, here is the message:\n\n\"Hello Ava.\"  \n"))
        let service = makeService(runner: runner)
        let answer = try await service.generate(prompt: "p", systemPrompt: "s")
        XCTAssertEqual(answer, "Hello Ava.")
    }

    // MARK: - Errors

    func testNotInstalledCLIThrowsWithoutRunningAnything() async {
        let runner = FakeRunner(result: ok("never"))
        let service = makeService(installed: [], runner: runner)
        await assertThrows(service, .cliNotInstalled(.claudeCode))
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testTimeoutMapsToTimedOutError() async {
        let runner = FakeRunner(result: failed(exit: 137, timedOut: true))
        await assertThrows(makeService(runner: runner), .cliTimedOut(.claudeCode, seconds: 30))
    }

    func testAuthFailuresMapToNotSignedIn() async {
        let samples = [
            "Error: 401 Unauthorized",
            "Invalid API key · Please run /login",
            "You are not logged in. Run `codex login`.",
            "authentication_error: token expired",
        ]
        for stderr in samples {
            let runner = FakeRunner(result: failed(stderr: stderr))
            await assertThrows(makeService(runner: runner), .cliNotSignedIn(.claudeCode), stderr)
        }
    }

    func testAuthTextInStdoutOfAFailedRunStillCountsAsNotSignedIn() async {
        let runner = FakeRunner(result: failed(stdout: "Please run /login to continue"))
        await assertThrows(makeService(runner: runner), .cliNotSignedIn(.claudeCode))
    }

    func testCommandNotFoundMapsToNotInstalled() async {
        let runner = FakeRunner(result: failed(exit: 127, stderr: "zsh: command not found: claude"))
        await assertThrows(makeService(runner: runner), .cliNotInstalled(.claudeCode))
    }

    func testOtherNonZeroExitIncludesShortStderrExcerpt() async {
        let longTail = String(repeating: "x", count: 500)
        let runner = FakeRunner(result: failed(exit: 2, stderr: "model overloaded \(longTail)"))
        do {
            _ = try await makeService(runner: runner).generate(prompt: "p", systemPrompt: "s")
            XCTFail("expected a failure")
        } catch let RewriteError.cliFailed(cli, exitCode, detail) {
            XCTAssertEqual(cli, .claudeCode)
            XCTAssertEqual(exitCode, 2)
            XCTAssertTrue(detail.hasPrefix("model overloaded"))
            XCTAssertLessThan(detail.count, 260)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testEmptyOutputThrowsEmptyOutput() async {
        let runner = FakeRunner(result: ok("  \n "))
        await assertThrows(makeService(runner: runner), .emptyOutput)
    }

    func testRunnerErrorsPropagate() async {
        let runner = FakeRunner(result: .failure(RewriteError.launchFailed("boom")))
        await assertThrows(makeService(runner: runner), .launchFailed("boom"))
    }

    func testFailureMappingForSuccessIsNil() {
        let result = AssistantCLIProcessResult(stdout: "x", stderr: "warning: login", exitCode: 0, timedOut: false)
        XCTAssertNil(AssistantCLIService.failure(from: result, cli: .codex, timeout: 30))
    }

    func testErrorMessagesNameTheCLI() {
        XCTAssertTrue(RewriteError.cliNotInstalled(.codex).errorDescription!.contains("Codex"))
        XCTAssertTrue(RewriteError.cliNotSignedIn(.antigravity).errorDescription!.contains("Antigravity"))
        XCTAssertTrue(RewriteError.cliTimedOut(.claudeCode, seconds: 30).errorDescription!.contains("30 seconds"))
    }

    private func assertThrows(
        _ service: AssistantCLIService,
        _ expected: RewriteError,
        _ note: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await service.generate(prompt: "p", systemPrompt: "s")
            XCTFail("expected \(expected) \(note)", file: file, line: line)
        } catch let error as RewriteError {
            XCTAssertEqual(error, expected, note, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }
}
