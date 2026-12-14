import Foundation

/// One selectable model for a CLI.
struct AssistantCLIModelOption: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var displayName: String
    var detail: String?
    /// Effort levels this model accepts, when the CLI reports them (Codex does).
    var supportedEfforts: [String]?
    var defaultEffort: String?
}

/// The model list for one CLI plus which entry to use by default.
struct AssistantCLIModelCatalog: Codable, Equatable, Sendable {
    var models: [AssistantCLIModelOption]
    var defaultModelID: String?

    func option(for id: String) -> AssistantCLIModelOption? {
        models.first(where: { $0.id == id })
    }

    /// Effort choices valid for `modelID` under `cli`.
    func effortLevels(for cli: AssistantCLI, modelID: String) -> [String] {
        switch cli {
        case .claudeCode, .antigravity:
            return cli.staticEffortLevels
        case .codex:
            let id = modelID.isEmpty ? defaultModelID ?? "" : modelID
            if let levels = option(for: id)?.supportedEfforts, !levels.isEmpty {
                return levels
            }
            return cli.staticEffortLevels
        }
    }

    /// Lowest effort level offered for the model (the default we want: fast answers).
    func defaultEffort(for cli: AssistantCLI, modelID: String) -> String {
        let levels = effortLevels(for: cli, modelID: modelID)
        if levels.contains(cli.defaultEffort) { return cli.defaultEffort }
        return levels.first ?? cli.defaultEffort
    }
}

enum AssistantCLIModelCatalogParser {
    enum ParseError: Error, Equatable {
        case noJSON
        case unexpectedShape
    }

    /// Claude Code has no list command; these aliases always resolve to the latest version.
    static let claudeCatalog = AssistantCLIModelCatalog(
        models: [
            AssistantCLIModelOption(id: "haiku", displayName: "Haiku", detail: "Fastest"),
            AssistantCLIModelOption(id: "sonnet", displayName: "Sonnet", detail: "Balanced"),
            AssistantCLIModelOption(id: "opus", displayName: "Opus", detail: "Most capable"),
            AssistantCLIModelOption(id: "fable", displayName: "Fable", detail: nil),
        ],
        defaultModelID: "haiku"
    )

    /// Parses the output of `codex debug models`.
    static func parseCodex(_ output: String) throws -> AssistantCLIModelCatalog {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else {
            throw ParseError.noJSON
        }
        let jsonText = String(output[start...end])
        guard
            let root = try JSONSerialization.jsonObject(with: Data(jsonText.utf8)) as? [String: Any],
            let rawModels = root["models"] as? [[String: Any]]
        else {
            throw ParseError.unexpectedShape
        }

        struct Entry {
            let option: AssistantCLIModelOption
            let priority: Double
            let index: Int
        }

        var entries: [Entry] = []
        for (index, raw) in rawModels.enumerated() {
            guard let slug = raw["slug"] as? String, !slug.isEmpty else { continue }
            guard (raw["visibility"] as? String) == "list" else { continue }
            let efforts = (raw["supported_reasoning_levels"] as? [[String: Any]])?
                .compactMap { $0["effort"] as? String }
            let option = AssistantCLIModelOption(
                id: slug,
                displayName: (raw["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? slug,
                detail: raw["description"] as? String,
                supportedEfforts: efforts?.isEmpty == false ? efforts : nil,
                defaultEffort: raw["default_reasoning_level"] as? String
            )
            let priority = (raw["priority"] as? NSNumber)?.doubleValue ?? Double.greatestFiniteMagnitude
            entries.append(Entry(option: option, priority: priority, index: index))
        }

        let ordered = entries
            .sorted { ($0.priority, $0.index) < ($1.priority, $1.index) }
            .map(\.option)
        return AssistantCLIModelCatalog(models: ordered, defaultModelID: codexDefaultModelID(in: ordered))
    }

    /// Newest (lowest priority number, i.e. first in order) model described as "fast";
    /// otherwise the last listed model.
    static func codexDefaultModelID(in orderedModels: [AssistantCLIModelOption]) -> String? {
        if let fast = orderedModels.first(where: { ($0.detail ?? "").lowercased().contains("fast") }) {
            return fast.id
        }
        return orderedModels.last?.id
    }

    /// Parses the output of `agy models`: a status line, then `id<TAB>Display Name` lines.
    static func parseAntigravity(_ output: String) -> AssistantCLIModelCatalog {
        var models: [AssistantCLIModelOption] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let id = parts[0].trimmingCharacters(in: .whitespaces)
            let name = parts[1].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, !id.contains(" ") else { continue }
            models.append(AssistantCLIModelOption(id: id, displayName: name.isEmpty ? id : name, detail: nil))
        }
        // The list doesn't say which model is smallest, so no default: leave it to the CLI.
        return AssistantCLIModelCatalog(models: models, defaultModelID: nil)
    }
}

/// Loads a CLI's model list by running its list command, and caches the last good result.
struct AssistantCLIModelCatalogLoader: Sendable {
    var runner: any AssistantCLIProcessRunning
    var locator: AssistantCLILocator
    var loginPath: @Sendable () -> String?
    var workspace: @Sendable () throws -> URL
    var timeout: TimeInterval = 20

    static func live() -> AssistantCLIModelCatalogLoader {
        AssistantCLIModelCatalogLoader(
            runner: AssistantCLIPosixRunner(),
            locator: .live,
            loginPath: { AssistantCLIEnvironment.loginShellPath() },
            workspace: { try AssistantCLIWorkspace.ensureDirectory() }
        )
    }

    enum LoadError: LocalizedError, Equatable {
        case notInstalled
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .notInstalled: return "CLI not installed."
            case .failed(let detail): return detail
            }
        }
    }

    func load(for cli: AssistantCLI) async throws -> AssistantCLIModelCatalog {
        switch cli {
        case .claudeCode:
            return AssistantCLIModelCatalogParser.claudeCatalog
        case .codex, .antigravity:
            let locator = self.locator
            guard let path = await Task.detached(operation: { locator.path(for: cli) }).value else {
                throw LoadError.notInstalled
            }
            let subcommand = cli == .codex ? "debug models" : "models"
            let loginPath = self.loginPath
            let environment = await Task.detached {
                AssistantCLIEnvironment.environment(loginPath: loginPath())
            }.value
            let result = try await runner.run(
                command: "\(AssistantCLICommandBuilder.quote(path, always: true)) \(subcommand)",
                stdin: "",
                workingDirectory: try workspace(),
                environment: environment,
                timeout: timeout
            )
            if result.timedOut { throw LoadError.failed("Timed out loading the model list.") }
            guard result.exitCode == 0 else {
                let detail = AssistantCLIService.excerpt(result.stderr.isEmpty ? result.stdout : result.stderr)
                throw LoadError.failed(detail.isEmpty ? "Model list command failed." : detail)
            }
            if cli == .codex {
                do {
                    return try AssistantCLIModelCatalogParser.parseCodex(result.stdout)
                } catch {
                    throw LoadError.failed("Couldn't read the model list.")
                }
            }
            let catalog = AssistantCLIModelCatalogParser.parseAntigravity(result.stdout)
            if catalog.models.isEmpty { throw LoadError.failed("The model list was empty.") }
            return catalog
        }
    }
}

/// UserDefaults-backed cache of the last model list per CLI.
struct AssistantCLIModelCatalogCache {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func key(_ cli: AssistantCLI) -> String { "assistantCLIModelCatalog.\(cli.rawValue)" }

    func load(_ cli: AssistantCLI) -> AssistantCLIModelCatalog? {
        guard let data = defaults.data(forKey: key(cli)) else { return nil }
        return try? JSONDecoder().decode(AssistantCLIModelCatalog.self, from: data)
    }

    func save(_ catalog: AssistantCLIModelCatalog, for cli: AssistantCLI) {
        if let data = try? JSONEncoder().encode(catalog) {
            defaults.set(data, forKey: key(cli))
        }
    }
}
