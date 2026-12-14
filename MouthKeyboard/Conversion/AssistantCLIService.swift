import Foundation

enum RewriteError: LocalizedError, Equatable {
    case cancelled
    case emptyOutput
    case cliNotInstalled(AssistantCLI)
    case cliNotSignedIn(AssistantCLI)
    case cliTimedOut(AssistantCLI, seconds: Int)
    case cliFailed(AssistantCLI, exitCode: Int32, detail: String)
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Rewrite was cancelled."
        case .emptyOutput:
            return "The assistant returned an empty answer."
        case .cliNotInstalled(let cli):
            return "\(cli.displayName) isn't installed. Choose another assistant in Settings."
        case .cliNotSignedIn(let cli):
            return "\(cli.displayName) isn't signed in. Open it in Terminal, sign in, then try again."
        case .cliTimedOut(let cli, let seconds):
            return "\(cli.displayName) didn't answer within \(seconds) seconds."
        case .cliFailed(let cli, let exitCode, let detail):
            let suffix = detail.isEmpty ? "" : ": \(detail)"
            return "\(cli.displayName) failed (exit \(exitCode))\(suffix)"
        case .launchFailed(let detail):
            return "Couldn't start the assistant command: \(detail)"
        }
    }
}

/// Anything that turns a prompt into text. The only production implementation is
/// `AssistantCLIService`.
protocol Rewriting: Sendable {
    /// Raw generation with a caller-supplied system prompt. No rewrite framing is added.
    func generate(prompt: String, systemPrompt: String) async throws -> String
}

/// Sends every request to the user's signed-in command-line agent, one process per request.
/// The instructions and the user's text go to the process on standard input; the command
/// line itself never contains the user's text.
final class AssistantCLIService: Rewriting, Sendable {
    static let defaultTimeout: TimeInterval = 30

    typealias ConfigProvider = @Sendable () async -> AssistantCLIConfig

    private let configProvider: ConfigProvider
    private let locator: AssistantCLILocator
    private let runner: any AssistantCLIProcessRunning
    private let loginPath: @Sendable () -> String?
    private let workspace: @Sendable () throws -> URL
    private let timeout: TimeInterval

    init(
        configProvider: @escaping ConfigProvider,
        locator: AssistantCLILocator = .live,
        runner: any AssistantCLIProcessRunning = AssistantCLIPosixRunner(),
        loginPath: @escaping @Sendable () -> String? = { AssistantCLIEnvironment.loginShellPath() },
        workspace: @escaping @Sendable () throws -> URL = { try AssistantCLIWorkspace.ensureDirectory() },
        timeout: TimeInterval = AssistantCLIService.defaultTimeout
    ) {
        self.configProvider = configProvider
        self.locator = locator
        self.runner = runner
        self.loginPath = loginPath
        self.workspace = workspace
        self.timeout = timeout
    }

    func generate(prompt: String, systemPrompt: String) async throws -> String {
        if Task.isCancelled { throw RewriteError.cancelled }
        let config = await configProvider()

        let command: String
        if let custom = config.trimmedCustomCommand {
            command = custom
        } else {
            let locator = self.locator
            let path = await Task.detached { locator.path(for: config.cli) }.value
            guard let path else { throw RewriteError.cliNotInstalled(config.cli) }
            command = AssistantCLICommandBuilder.command(for: config, executablePath: path)
        }

        let loginPath = self.loginPath
        let environment = await Task.detached {
            AssistantCLIEnvironment.environment(loginPath: loginPath())
        }.value
        let directory: URL
        do {
            directory = try workspace()
        } catch {
            throw RewriteError.launchFailed("couldn't create the assistant workspace folder")
        }

        let result = try await runner.run(
            command: command,
            stdin: AssistantCLICommandBuilder.standardInput(systemPrompt: systemPrompt, prompt: prompt),
            workingDirectory: directory,
            environment: environment,
            timeout: timeout
        )
        if Task.isCancelled { throw RewriteError.cancelled }

        if let failure = Self.failure(from: result, cli: config.cli, timeout: timeout) {
            throw failure
        }
        let answer = AssistantPrompts.sanitizeGeneratedOutput(result.stdout)
        guard !answer.isEmpty else { throw RewriteError.emptyOutput }
        return answer
    }

    // MARK: - Error mapping

    /// Maps a finished process to a user-facing error, or `nil` when it succeeded.
    static func failure(
        from result: AssistantCLIProcessResult,
        cli: AssistantCLI,
        timeout: TimeInterval
    ) -> RewriteError? {
        if result.timedOut {
            return .cliTimedOut(cli, seconds: Int(timeout.rounded()))
        }
        guard result.exitCode != 0 else { return nil }

        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = (stderr + "\n" + stdout).lowercased()

        if result.exitCode == 127 || combined.contains("command not found") {
            return .cliNotInstalled(cli)
        }
        if looksLikeAuthFailure(combined) {
            return .cliNotSignedIn(cli)
        }
        return .cliFailed(cli, exitCode: result.exitCode, detail: excerpt(stderr.isEmpty ? stdout : stderr))
    }

    static func looksLikeAuthFailure(_ lowercasedText: String) -> Bool {
        if lowercasedText.range(of: #"\b401\b"#, options: .regularExpression) != nil { return true }
        let markers = [
            "unauthorized", "not logged in", "not signed in", "please log in", "please login",
            "please sign in", "log in", "login", "sign in", "authenticat", "invalid api key",
            "invalid x-api-key", "credentials", "oauth",
        ]
        return markers.contains { lowercasedText.contains($0) }
    }

    static func excerpt(_ text: String, limit: Int = 200) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if collapsed.count <= limit { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }
}

extension AssistantCLIService {
    /// The app-wide service, reading the user's current CLI settings on every request.
    static let shared = AssistantCLIService(configProvider: {
        await MainActor.run { ShellPreferences.shared.assistantCLIConfig }
    })
}
