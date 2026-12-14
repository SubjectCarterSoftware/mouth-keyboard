import Combine
import Foundation

/// Drives the assistant-CLI block of the settings screen: which CLIs are installed,
/// the model / thinking lists, the editable command, and the Test button.
@MainActor
final class AssistantCLISettingsViewModel: ObservableObject {
    enum TestState: Equatable {
        case idle
        case running
        case success(text: String, seconds: Double)
        case failure(String)
    }

    static let sampleDictation =
        "um so yeah i think we should like move the meeting to thursday because uh friday is kinda packed"
    static let sampleRequest = "Clean this up: \(sampleDictation)"
    /// Picker tag for "type my own model ID".
    static let customModelTag = "__custom__"

    typealias ServiceFactory = (@escaping AssistantCLIService.ConfigProvider) -> any Rewriting

    @Published private(set) var installedPaths: [AssistantCLI: String] = [:]
    @Published private(set) var hasCheckedInstalled = false
    @Published private(set) var catalog: AssistantCLIModelCatalog?
    @Published private(set) var isLoadingModels = false
    @Published private(set) var modelListNote: String?
    @Published private(set) var testState: TestState = .idle
    @Published var isCustomModelSelected = false

    private let preferences: ShellPreferences
    private let locator: AssistantCLILocator
    private let loader: AssistantCLIModelCatalogLoader
    private let cache: AssistantCLIModelCatalogCache
    private let makeService: ServiceFactory
    private var loadTask: Task<Void, Never>?
    private var testTask: Task<Void, Never>?
    private var loadGeneration = 0

    init(
        preferences: ShellPreferences,
        locator: AssistantCLILocator = .live,
        loader: AssistantCLIModelCatalogLoader = .live(),
        cache: AssistantCLIModelCatalogCache = AssistantCLIModelCatalogCache(),
        makeService: ServiceFactory? = nil
    ) {
        self.preferences = preferences
        self.locator = locator
        self.loader = loader
        self.cache = cache
        self.makeService = makeService ?? { provider in
            AssistantCLIService(configProvider: provider)
        }
        self.catalog = cache.load(preferences.assistantCLIConfig.cli)
            ?? (preferences.assistantCLIConfig.cli == .claudeCode ? AssistantCLIModelCatalogParser.claudeCatalog : nil)
        syncCustomModelFlag()
    }

    deinit {
        loadTask?.cancel()
        testTask?.cancel()
    }

    var config: AssistantCLIConfig { preferences.assistantCLIConfig }

    // MARK: - Derived values

    func isInstalled(_ cli: AssistantCLI) -> Bool {
        installedPaths[cli] != nil
    }

    var generatedCommand: String {
        AssistantCLICommandBuilder.command(for: config, executablePath: installedPaths[config.cli])
    }

    var isCommandEdited: Bool { config.customCommand != nil }

    /// What the command box shows: the user's edited text, or the generated command.
    var commandText: String {
        config.customCommand ?? generatedCommand
    }

    /// Called as the user types. Text identical to the generated command clears the edit.
    func setCommandText(_ text: String) {
        if text == generatedCommand {
            preferences.assistantCLIConfig.customCommand = nil
        } else {
            preferences.assistantCLIConfig.customCommand = text
        }
        objectWillChange.send()
    }

    func resetCommand() {
        preferences.assistantCLIConfig.customCommand = nil
        objectWillChange.send()
    }

    var modelOptions: [AssistantCLIModelOption] { catalog?.models ?? [] }

    var effortChoices: [String] {
        var levels = catalog?.effortLevels(for: config.cli, modelID: config.model) ?? config.cli.staticEffortLevels
        let current = config.effort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty, !levels.contains(current) { levels.append(current) }
        return levels
    }

    /// The value shown by the model picker.
    var modelPickerSelection: String {
        if isCustomModelSelected { return Self.customModelTag }
        return config.model
    }

    var accessNote: String? {
        guard config.cli.treatsNoAccessAsReadOnly else { return nil }
        return "\(config.cli.displayName) has no text-only mode, so “No access” is the same as read-only here."
    }

    // MARK: - Actions

    func refreshInstalled() async {
        let locator = self.locator
        let found = await Task.detached { () -> [AssistantCLI: String] in
            var paths: [AssistantCLI: String] = [:]
            for cli in AssistantCLI.allCases {
                if let path = locator.path(for: cli) { paths[cli] = path }
            }
            return paths
        }.value
        installedPaths = found
        hasCheckedInstalled = true
    }

    func selectCLI(_ cli: AssistantCLI) {
        guard cli != config.cli, isInstalled(cli) else { return }
        let previous = config
        var next = AssistantCLIConfig(cli: cli, access: previous.access, customCommand: previous.customCommand)
        let cached = cache.load(cli) ?? (cli == .claudeCode ? AssistantCLIModelCatalogParser.claudeCatalog : nil)
        if cli == .codex, let cached, let defaultID = cached.defaultModelID {
            next.model = defaultID
            next.effort = cached.defaultEffort(for: cli, modelID: defaultID)
        }
        catalog = cached
        modelListNote = nil
        isCustomModelSelected = false
        testState = .idle
        preferences.assistantCLIConfig = next
        loadModels(force: false)
    }

    func selectModel(tag: String) {
        if tag == Self.customModelTag {
            isCustomModelSelected = true
            return
        }
        isCustomModelSelected = false
        setModel(tag)
    }

    func setModel(_ model: String) {
        preferences.assistantCLIConfig.model = model
        // Keep the thinking level valid for the new model.
        let levels = catalog?.effortLevels(for: config.cli, modelID: model) ?? config.cli.staticEffortLevels
        if !levels.contains(config.effort) {
            preferences.assistantCLIConfig.effort = catalog?.defaultEffort(for: config.cli, modelID: model)
                ?? config.cli.defaultEffort
        }
        objectWillChange.send()
    }

    func setEffort(_ effort: String) {
        preferences.assistantCLIConfig.effort = effort
        objectWillChange.send()
    }

    func setAccess(_ access: AssistantCLIAccess) {
        preferences.assistantCLIConfig.access = access
        objectWillChange.send()
    }

    /// Shows the cached list at once, then refreshes it in the background.
    func loadModels(force: Bool) {
        let cli = config.cli
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration

        if !force, let cached = cache.load(cli) {
            catalog = cached
        } else if cli == .claudeCode {
            catalog = AssistantCLIModelCatalogParser.claudeCatalog
        }
        syncCustomModelFlag()
        guard cli != .claudeCode || force else {
            isLoadingModels = false
            return
        }

        isLoadingModels = true
        modelListNote = nil
        let loader = self.loader
        loadTask = Task { [weak self] in
            do {
                let fresh = try await loader.load(for: cli)
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.cache.save(fresh, for: cli)
                self.catalog = fresh
                self.isLoadingModels = false
                self.applyDefaultsIfNeeded(from: fresh)
                self.syncCustomModelFlag()
            } catch {
                guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
                self.isLoadingModels = false
                let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.modelListNote = "Couldn't load the model list (\(detail)). You can still type a model ID."
            }
        }
    }

    /// Codex starts without a model; once its list arrives, pick the fast default.
    private func applyDefaultsIfNeeded(from catalog: AssistantCLIModelCatalog) {
        guard config.cli == .codex, config.model.isEmpty, let defaultID = catalog.defaultModelID else { return }
        preferences.assistantCLIConfig.model = defaultID
        preferences.assistantCLIConfig.effort = catalog.defaultEffort(for: .codex, modelID: defaultID)
    }

    private func syncCustomModelFlag() {
        let model = config.model
        if model.isEmpty {
            isCustomModelSelected = false
        } else if let catalog {
            isCustomModelSelected = catalog.option(for: model) == nil
        } else {
            isCustomModelSelected = false
        }
    }

    func runTest() {
        guard testState != .running else { return }
        testTask?.cancel()
        testState = .running
        let currentConfig = config
        let systemPrompt = AssistantPrompts.resolveAssistantSystemPrompt(
            promptTemplate: preferences.rewriteSystemPromptPrefix,
            assistantName: preferences.activeTriggerProfile.activePrimary
        )
        let prompt = ExternalTextPromptBuilder.buildDirectBody(dictatedContent: Self.sampleRequest)
        let service = makeService({ currentConfig })
        testTask = Task { [weak self] in
            let started = Date()
            do {
                let text = try await service.generate(prompt: prompt, systemPrompt: systemPrompt)
                guard let self, !Task.isCancelled else { return }
                self.testState = .success(text: text, seconds: Date().timeIntervalSince(started))
            } catch {
                guard let self, !Task.isCancelled else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.testState = .failure(message)
            }
        }
    }

    /// The exact instructions sent ahead of every request.
    var instructionsText: String {
        AssistantPrompts.resolveAssistantSystemPrompt(
            promptTemplate: preferences.rewriteSystemPromptPrefix,
            assistantName: preferences.activeTriggerProfile.activePrimary
        )
    }
}
