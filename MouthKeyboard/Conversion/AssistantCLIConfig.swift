import Foundation

/// The signed-in command-line agents Mouth Keyboard can hand text to.
enum AssistantCLI: String, Codable, CaseIterable, Identifiable, Sendable {
    case claudeCode
    case codex
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    /// Name of the executable on disk / on PATH.
    var executableName: String {
        switch self {
        case .claudeCode: return "claude"
        case .codex: return "codex"
        case .antigravity: return "agy"
        }
    }

    /// Model used when the user has not picked one. Blank means "the CLI's own default".
    /// Codex's default comes from its live model list instead (see `AssistantCLIModelCatalog`).
    var defaultModel: String {
        switch self {
        case .claudeCode: return "haiku"
        case .codex, .antigravity: return ""
        }
    }

    var defaultEffort: String { "low" }

    /// Effort levels that are valid for every model of this CLI. Codex varies per model,
    /// so this is only its fallback when no model list is loaded.
    var staticEffortLevels: [String] {
        switch self {
        case .claudeCode: return ["low", "medium", "high", "xhigh", "max"]
        case .codex: return ["low", "medium", "high", "xhigh"]
        case .antigravity: return ["none", "low", "medium", "high", "xhigh", "max"]
        }
    }

    /// Codex and Antigravity have no "no tools at all" switch; their strictest
    /// sandbox is read-only.
    var treatsNoAccessAsReadOnly: Bool {
        switch self {
        case .claudeCode: return false
        case .codex, .antigravity: return true
        }
    }

    /// Directories checked (in order) before falling back to a login-shell lookup.
    func commonDirectories(home: String) -> [String] {
        [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.claude/local",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
        ]
    }
}

enum AssistantCLIAccess: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case readOnly
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "No access — text in, text out (recommended)"
        case .readOnly: return "Read-only — can read files, can't change anything"
        case .full: return "Full access — can run commands and edit files"
        }
    }
}

/// Everything needed to run one request through a CLI. Persisted as JSON.
struct AssistantCLIConfig: Codable, Equatable, Sendable {
    var cli: AssistantCLI
    var model: String
    var effort: String
    var access: AssistantCLIAccess
    /// `nil` means "use the generated command". When set, it is run verbatim.
    var customCommand: String?

    init(
        cli: AssistantCLI,
        model: String? = nil,
        effort: String? = nil,
        access: AssistantCLIAccess = .none,
        customCommand: String? = nil
    ) {
        self.cli = cli
        self.model = model ?? cli.defaultModel
        self.effort = effort ?? cli.defaultEffort
        self.access = access
        self.customCommand = customCommand
    }

    /// First installed CLI in the order Claude Code, Codex, Antigravity; Claude Code if none.
    static func defaultConfig(installed: (AssistantCLI) -> Bool) -> AssistantCLIConfig {
        let cli = AssistantCLI.allCases.first(where: installed) ?? .claudeCode
        return AssistantCLIConfig(cli: cli)
    }

    var trimmedCustomCommand: String? {
        guard let customCommand else { return nil }
        return customCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : customCommand
    }
}

/// Builds the shell command line for a config. The user's text is never part of the
/// command: it travels on standard input.
enum AssistantCLICommandBuilder {
    static let claudeSystemPrompt =
        "Follow the instructions in the user message exactly. Output only the requested text."

    /// `executablePath` is the detected absolute path, or `nil` when the CLI isn't
    /// installed (the bare executable name is shown instead).
    static func command(for config: AssistantCLIConfig, executablePath: String?) -> String {
        let executable = quote(executablePath ?? config.cli.executableName, always: true)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effort = config.effort.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String]

        switch config.cli {
        case .claudeCode:
            parts = [
                executable,
                "-p",
                "--system-prompt", quote(claudeSystemPrompt, always: true),
                "--no-session-persistence",
                "--strict-mcp-config",
                "--setting-sources", "''",
            ]
            if !model.isEmpty { parts += ["--model", quote(model)] }
            if !effort.isEmpty { parts += ["--effort", quote(effort)] }
            switch config.access {
            case .none: parts += ["--tools", "''"]
            case .readOnly: parts += ["--tools", "Read,Grep,Glob"]
            case .full: parts += ["--dangerously-skip-permissions"]
            }

        case .codex:
            parts = [
                executable,
                "exec",
                "--ignore-user-config",
                "--skip-git-repo-check",
                "--ephemeral",
            ]
            if !model.isEmpty { parts += ["-m", quote(model)] }
            if !effort.isEmpty { parts += ["-c", quote("model_reasoning_effort=\(effort)")] }
            switch config.access {
            case .none, .readOnly: parts += ["--sandbox", "read-only"]
            case .full: parts += ["--dangerously-bypass-approvals-and-sandbox"]
            }
            parts.append("-")

        case .antigravity:
            parts = [executable, "--print-timeout", "30s"]
            if !model.isEmpty { parts += ["--model", quote(model)] }
            if !effort.isEmpty { parts += ["--effort", quote(effort)] }
            switch config.access {
            case .none, .readOnly: parts += ["--mode", "plan", "--sandbox"]
            case .full: parts += ["--dangerously-skip-permissions"]
            }
            // agy does not read stdin for -p, so the shell's own `cat` feeds it. Inside
            // double quotes the substituted text is not re-expanded.
            parts += ["-p", "\"$(cat)\""]
        }

        return parts.joined(separator: " ")
    }

    /// The command that actually runs: the user's edited text if present, otherwise generated.
    static func effectiveCommand(for config: AssistantCLIConfig, executablePath: String?) -> String {
        config.trimmedCustomCommand ?? command(for: config, executablePath: executablePath)
    }

    /// Single-quotes a shell word. Plain tokens (`haiku`, `gpt-6-luna`, `a/b:c`) are left bare
    /// unless `always` is set.
    static func quote(_ value: String, always: Bool = false) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/@+=-")
        let isPlain = !value.isEmpty && value.unicodeScalars.allSatisfy { safe.contains($0) }
        if isPlain && !always { return value }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The single text sent on stdin: instructions, a blank line, then the user content.
    static func standardInput(systemPrompt: String, prompt: String) -> String {
        let instructions = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if instructions.isEmpty { return prompt }
        return instructions + "\n\n" + prompt
    }
}
