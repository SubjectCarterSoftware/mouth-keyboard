import Foundation
import FluidAudio

// MARK: - Error Types

enum TranscriptionError: LocalizedError, Equatable {
    case modelLoadFailed
    case noModel
    case inferenceFailed
    case noSpeechDetected

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed:
            return "Failed to load the transcription model."
        case .noModel:
            return "The transcription model is not ready. It may still be downloading."
        case .inferenceFailed:
            return "Transcription failed."
        case .noSpeechDetected:
            return "No speech was detected in the audio samples."
        }
    }
}

// MARK: - Protocol

protocol SpeechTranscribing: Sendable {
    func prepare(model: TranscriptionModelChoice) async throws
    func transcribe(samples: [Float]) async throws -> String
    func loadedModelChoice() async -> TranscriptionModelChoice?
    func loadingModelChoice() async -> TranscriptionModelChoice?
    func scheduleIdleUnload(afterNanoseconds duration: UInt64) async
    func cancelScheduledUnload() async
    func unload() async
    func deleteDownloadedModel(for model: TranscriptionModelChoice) async throws
}

extension SpeechTranscribing {
    func prepare(model: TranscriptionModelChoice) async throws {}
    func loadedModelChoice() async -> TranscriptionModelChoice? { nil }
    func loadingModelChoice() async -> TranscriptionModelChoice? { nil }
    func scheduleIdleUnload(afterNanoseconds duration: UInt64) async {}
    func cancelScheduledUnload() async {}
    func unload() async {}
    func deleteDownloadedModel(for model: TranscriptionModelChoice) async throws {}
}

// MARK: - Actor

actor TranscriptionService: SpeechTranscribing {
    static let idleUnloadDelayNanoseconds: UInt64 = 30 * 1_000_000_000
    static let shared = TranscriptionService()

    /// The ASR engine rejects clips shorter than one second, so shorter
    /// recordings are padded with trailing silence.
    static let minimumSampleCount = ASRConstants.minimumRequiredSamples(forSampleRate: 16_000)

    struct PreparedModel: Sendable {
        final class ManagerBox: @unchecked Sendable {
            let manager: AsrManager

            init(_ manager: AsrManager) {
                self.manager = manager
            }
        }

        let token: UUID
        let pipeline: ManagerBox?

        init(manager: AsrManager) {
            token = UUID()
            pipeline = ManagerBox(manager)
        }

        init(testToken: UUID = UUID()) {
            token = testToken
            pipeline = nil
        }
    }

    typealias Loader = @Sendable (_ model: TranscriptionModelChoice, _ directory: URL) async throws -> PreparedModel
    /// `progressHandler` is only called when the engine reports real progress;
    /// until then the UI shows an indeterminate download.
    typealias FileDownloader =
        @Sendable (
            _ model: TranscriptionModelChoice,
            _ progressHandler: @Sendable @escaping (Progress) -> Void
        ) async throws -> URL
    typealias Transcriber = @Sendable (_ model: PreparedModel, _ samples: [Float]) async throws -> String
    typealias Unloader = @Sendable (_ model: PreparedModel) async -> Void


    private let loader: Loader
    private let fileDownloader: FileDownloader
    private let transcriber: Transcriber
    private let unloader: Unloader
    private let hasCustomLoader: Bool
    private let hasCustomFileDownloader: Bool

    private var cachedModel: PreparedModel?
    private var currentModelChoiceStorage: TranscriptionModelChoice?
    private var loadingModelChoiceStorage: TranscriptionModelChoice?
    private var loadTask: Task<PreparedModel, Error>?
    private var fileDownloadTasks: [TranscriptionModelChoice: Task<URL, Error>] = [:]
    private var fileDownloadProgressObservers: [TranscriptionModelChoice: [UUID: @Sendable (Progress) -> Void]] = [:]
    private var idleUnloadTask: Task<Void, Never>?
    /// Where model files live. `nil` means the real Application Support folder;
    /// tests pass a temporary folder so they can never touch the user's model.
    private let modelsBaseURL: URL?

    init(
        modelsBaseURL: URL? = nil,
        loader: Loader? = nil,
        fileDownloader: FileDownloader? = nil,
        transcriber: @escaping Transcriber = TranscriptionService.defaultTranscriber,
        unloader: @escaping Unloader = TranscriptionService.defaultUnloader
    ) {
        self.modelsBaseURL = modelsBaseURL
        self.hasCustomLoader = loader != nil
        self.hasCustomFileDownloader = fileDownloader != nil
        self.loader = loader ?? TranscriptionService.makeDefaultLoader()
        self.fileDownloader = fileDownloader ?? { model, progressHandler in
            try await TranscriptionService.downloadModelFilesForDefaultDownloader(model, progressHandler: progressHandler)
        }
        self.transcriber = transcriber
        self.unloader = unloader
    }

    func prepare(model: TranscriptionModelChoice) async throws {
        _ = try await resolveModel(for: model)
    }

    func prepare(model: String = TranscriptionModelChoice.parakeetV2.rawValue) async throws {
        guard let choice = TranscriptionModelChoice.resolvedStoredValue(model) else {
            throw TranscriptionError.modelLoadFailed
        }
        _ = try await resolveModel(for: choice)
    }

    func transcribe(samples: [Float]) async throws -> String {
        guard let cachedModel else {
            throw TranscriptionError.noModel
        }

        return try await transcriber(cachedModel, samples)
    }

    func loadedModelChoice() async -> TranscriptionModelChoice? {
        cachedModel == nil ? nil : currentModelChoiceStorage
    }

    func loadingModelChoice() async -> TranscriptionModelChoice? {
        loadingModelChoiceStorage
    }

    func scheduleIdleUnload(afterNanoseconds duration: UInt64) async {
        idleUnloadTask?.cancel()
        idleUnloadTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: duration)
            } catch {
                return
            }

            guard let self else { return }
            await self.unload()
        }
    }

    func cancelScheduledUnload() async {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    func unload() async {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        loadTask?.cancel()
        loadTask = nil
        loadingModelChoiceStorage = nil
        await unloadCurrentModel()
    }

    func deleteDownloadedModel(for model: TranscriptionModelChoice) async throws {
        if currentModelChoiceStorage == model || loadingModelChoiceStorage == model {
            await unload()
        }

        fileDownloadTasks[model]?.cancel()
        fileDownloadTasks[model] = nil
        fileDownloadProgressObservers[model] = nil
        try Self.deleteDownloadedModelFiles(for: model, baseURL: modelsBaseURL)
    }

    func downloadFiles(
        for model: TranscriptionModelChoice,
        progressHandler: @Sendable @escaping (Progress) -> Void = { _ in }
    ) async throws -> URL {
        let observerID = UUID()
        fileDownloadProgressObservers[model, default: [:]][observerID] = progressHandler
        defer {
            fileDownloadProgressObservers[model]?.removeValue(forKey: observerID)
            if fileDownloadProgressObservers[model]?.isEmpty == true {
                fileDownloadProgressObservers.removeValue(forKey: model)
            }
        }

        if let existingTask = fileDownloadTasks[model] {
            let directory = try await existingTask.value
            progressHandler(completedProgress())
            return directory
        }

        try Self.deleteIncompleteDownloadedModelFilesIfNeeded(for: model)

        let fileDownloader = self.fileDownloader
        let task = Task { [self, fileDownloader, model] in
            try await fileDownloader(model) { progress in
                Task {
                    await self.broadcastFileDownloadProgress(progress, for: model)
                }
            }
        }
        fileDownloadTasks[model] = task

        do {
            let directory = try await task.value
            fileDownloadTasks[model] = nil
            progressHandler(completedProgress())
            return directory
        } catch {
            fileDownloadTasks[model] = nil
            throw error
        }
    }

    private func resolveModel(for model: TranscriptionModelChoice) async throws -> PreparedModel {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil

        if let cachedModel, currentModelChoiceStorage == model {
            return cachedModel
        }

        if let loadTask, loadingModelChoiceStorage == model {
            return try await loadTask.value
        }

        if loadingModelChoiceStorage != model {
            loadTask?.cancel()
            loadTask = nil
            loadingModelChoiceStorage = nil
        }

        if currentModelChoiceStorage != model {
            await unloadCurrentModel()
        }

        let loader = self.loader
        let task = Task { [hasCustomLoader, hasCustomFileDownloader, loader, model, self] in
            if hasCustomLoader && !hasCustomFileDownloader {
                return try await loader(model, Self.downloadedModelDirectory(for: model, baseURL: modelsBaseURL))
            }

            // Prefer already-downloaded local artifacts to avoid stalling on
            // remote snapshot checks when the model is already present.
            if !hasCustomLoader && !hasCustomFileDownloader && Self.isModelDownloaded(model, baseURL: modelsBaseURL) {
                let localDirectory = Self.downloadedModelDirectory(for: model, baseURL: modelsBaseURL)
                do {
                    return try await loader(model, localDirectory)
                } catch {
                    try? Self.deleteDownloadedModelFiles(for: model)
                }
            }

            let directory = try await self.downloadFiles(for: model)
            return try await loader(model, directory)
        }
        loadTask = task
        loadingModelChoiceStorage = model

        do {
            let loadedModel = try await task.value
            cachedModel = loadedModel
            currentModelChoiceStorage = model
            loadTask = nil
            loadingModelChoiceStorage = nil
            return loadedModel
        } catch {
            loadTask = nil
            loadingModelChoiceStorage = nil
            throw TranscriptionError.modelLoadFailed
        }
    }

    private func unloadCurrentModel() async {
        if let cachedModel {
            await unloader(cachedModel)
        }
        cachedModel = nil
        currentModelChoiceStorage = nil
    }

    private func broadcastFileDownloadProgress(_ progress: Progress, for model: TranscriptionModelChoice) {
        guard let observers = fileDownloadProgressObservers[model]?.values else { return }
        for observer in observers {
            observer(progress)
        }
    }

    private static func makeDefaultLoader() -> Loader {
        { model, directory in
            let models = try await AsrModels.load(from: directory, version: asrVersion(for: model))
            let manager = AsrManager(config: .default, models: models)
            return PreparedModel(manager: manager)
        }
    }

    private static func defaultTranscriber(model: PreparedModel, samples: [Float]) async throws -> String {
        guard let manager = model.pipeline?.manager else {
            throw TranscriptionError.noModel
        }

        var paddedSamples = samples
        if paddedSamples.count < minimumSampleCount {
            paddedSamples.append(contentsOf: [Float](repeating: 0, count: minimumSampleCount - paddedSamples.count))
        }

        do {
            // Each recording is independent, so decode from a fresh decoder state.
            var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            let result = try await manager.transcribe(paddedSamples, decoderState: &decoderState)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else {
                throw TranscriptionError.noSpeechDetected
            }

            return text
        } catch let error as TranscriptionError {
            throw error
        } catch {
            throw TranscriptionError.inferenceFailed
        }
    }

    private static func defaultUnloader(model: PreparedModel) async {
        await model.pipeline?.manager.cleanup()
    }

    private static func asrVersion(for model: TranscriptionModelChoice) -> AsrModelVersion {
        switch model {
        case .parakeetV2: return .v2
        }
    }

    /// Downloads the model into `downloadedModelDirectory(for:)`, forwarding
    /// FluidAudio's download progress.
    private static func downloadModelFilesForDefaultDownloader(
        _ model: TranscriptionModelChoice,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        let directory = downloadedModelDirectory(for: model)
        return try await AsrModels.download(
            to: directory,
            version: asrVersion(for: model),
            progressHandler: { downloadProgress in
                // FluidAudio's fraction is byte-weighted: the download phase fills the
                // first half and Core ML compilation the second. Report only the
                // download half as 0...1 so the UI shows real bytes transferred.
                let downloadFraction: Double
                if case .compiling = downloadProgress.phase {
                    downloadFraction = 1
                } else {
                    downloadFraction = min(max(downloadProgress.fractionCompleted / 0.5, 0), 1)
                }
                let progress = Progress(totalUnitCount: 1_000)
                progress.completedUnitCount = Int64(downloadFraction * 1_000)
                progressHandler(progress)
            }
        )
    }

    static func downloadModelFiles(
        for model: TranscriptionModelChoice,
        progressHandler: @Sendable @escaping (Progress) -> Void = { _ in }
    ) async throws -> URL {
        try await shared.downloadFiles(for: model, progressHandler: progressHandler)
    }

    static func isModelDownloaded(
        _ model: TranscriptionModelChoice,
        baseURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> Bool {
        let directory = downloadedModelDirectory(for: model, baseURL: baseURL)
        guard fileManager.fileExists(atPath: directory.path) else {
            return false
        }
        return AsrModels.modelsExist(at: directory, version: asrVersion(for: model))
    }

    /// FluidAudio keeps each model in `<parent>/<repo folder name>`, so the
    /// directory name must match its repo folder name.
    static func downloadedModelDirectory(
        for model: TranscriptionModelChoice,
        baseURL: URL? = nil
    ) -> URL {
        let resolvedBaseURL = baseURL ?? persistentDownloadBaseURL()
        switch model {
        case .parakeetV2:
            // Ask FluidAudio for its folder name instead of hardcoding it: a
            // mismatch made the downloaded model look missing forever.
            return resolvedBaseURL.appendingPathComponent(Repo.parakeetV2.folderName, isDirectory: true)
        }
    }

    static func deleteDownloadedModelFiles(
        for model: TranscriptionModelChoice,
        baseURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        let directory = downloadedModelDirectory(for: model, baseURL: baseURL)
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
    }

    static func deleteIncompleteDownloadedModelFilesIfNeeded(
        for model: TranscriptionModelChoice,
        baseURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        let directory = downloadedModelDirectory(for: model, baseURL: baseURL)
        guard fileManager.fileExists(atPath: directory.path) else { return }
        guard !isModelDownloaded(model, baseURL: baseURL, fileManager: fileManager) else { return }
        try deleteDownloadedModelFiles(for: model, baseURL: baseURL, fileManager: fileManager)
    }

    private static func persistentDownloadBaseURL(fileManager: FileManager = .default) -> URL {
        // Keep downloads in the app's own Application Support area.
        if let appSupport = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            return appSupport
                .appendingPathComponent("MouthKeyboard", isDirectory: true)
                .appendingPathComponent("TranscriptionModel", isDirectory: true)
        }

        return fileManager.temporaryDirectory
            .appendingPathComponent("MouthKeyboard", isDirectory: true)
            .appendingPathComponent("TranscriptionModel", isDirectory: true)
    }

    private func completedProgress() -> Progress {
        let done = Progress(totalUnitCount: 1)
        done.completedUnitCount = 1
        return done
    }
}

@MainActor
final class TranscriptionModelLoadState: ObservableObject {
    struct ModelStatus: Equatable {
        let isDownloaded: Bool
        let isWarm: Bool
        let isLoading: Bool
        let isDownloading: Bool
        let isPrewarming: Bool
        let isDeleting: Bool
    }

    enum Phase: Equatable {
        case idle
        /// `progress` is nil while the engine reports none (indeterminate).
        case downloading(model: TranscriptionModelChoice, progress: Double?)
        case prewarming(model: TranscriptionModelChoice)
        case ready(model: TranscriptionModelChoice)
        case failed(model: TranscriptionModelChoice, message: String)

        var activeModel: TranscriptionModelChoice? {
            switch self {
            case .idle: return nil
            case .downloading(let model, _), .prewarming(let model), .ready(let model), .failed(let model, _): return model
            }
        }

        var downloadProgress: Double? {
            if case .downloading(_, let progress) = self {
                return progress
            }
            return nil
        }

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }

        var isTransferInFlight: Bool {
            switch self {
            case .downloading, .prewarming: return true
            case .idle, .ready, .failed: return false
            }
        }
    }

    static let shared = TranscriptionModelLoadState()

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var downloadedModels: Set<TranscriptionModelChoice> = []
    @Published private(set) var warmModel: TranscriptionModelChoice?
    @Published private(set) var loadingModel: TranscriptionModelChoice?
    @Published private(set) var deletingModel: TranscriptionModelChoice?

    private var downloadTask: Task<Void, Never>?
    private var statusRefreshTask: Task<Void, Never>?

    func startDownload(for model: TranscriptionModelChoice) {
        downloadTask?.cancel()
        phase = .downloading(model: model, progress: nil)
        refreshStatus()

        downloadTask = Task { [weak self] in
            guard let self else { return }

            do {
                _ = try await TranscriptionService.downloadModelFiles(for: model) { [weak self] progress in
                    guard !progress.isIndeterminate, progress.totalUnitCount > 0 else { return }
                    let fraction = min(max(progress.fractionCompleted, 0), 1)
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading(_, let current) = self.phase else { return }
                        // Keep the bar monotonic: FluidAudio runs several load passes.
                        self.phase = .downloading(model: model, progress: max(current ?? 0, fraction))
                    }
                }
                guard !Task.isCancelled else { return }

                // Prewarm: load the model so CoreML's first-time shader compilation
                // happens here rather than on the user's first activation.
                phase = .prewarming(model: model)
                refreshStatus()
                try? await TranscriptionService.shared.prepare(model: model)
                await TranscriptionService.shared.scheduleIdleUnload(
                    afterNanoseconds: TranscriptionService.idleUnloadDelayNanoseconds
                )
                guard !Task.isCancelled else { return }

                phase = .ready(model: model)
                refreshStatus()
            } catch is CancellationError {
                // A newer download request replaced this one.
            } catch {
                phase = .failed(model: model, message: error.localizedDescription)
                refreshStatus()
            }

            downloadTask = nil
        }
    }

    func status(for model: TranscriptionModelChoice) -> ModelStatus {
        let isPrewarming: Bool
        if case .prewarming(let m) = phase { isPrewarming = m == model } else { isPrewarming = false }
        return ModelStatus(
            isDownloaded: downloadedModels.contains(model),
            isWarm: warmModel == model,
            isLoading: loadingModel == model,
            isDownloading: phase.activeModel == model && phase.isDownloading,
            isPrewarming: isPrewarming,
            isDeleting: deletingModel == model
        )
    }

    func refreshStatus() {
        statusRefreshTask?.cancel()
        statusRefreshTask = Task { [weak self] in
            guard let self else { return }
            // Perform filesystem check off the main actor to avoid blocking the UI.
            let newDownloaded = await Task.detached {
                Set(TranscriptionModelChoice.allCases.filter { model in
                    TranscriptionService.isModelDownloaded(model)
                })
            }.value
            let warmModel = await TranscriptionService.shared.loadedModelChoice()
            let loadingModel = await TranscriptionService.shared.loadingModelChoice()
            guard !Task.isCancelled else { return }
            if self.downloadedModels != newDownloaded {
                self.downloadedModels = newDownloaded
            }
            if self.warmModel != warmModel {
                self.warmModel = warmModel
            }
            if self.loadingModel != loadingModel {
                self.loadingModel = loadingModel
            }
            self.statusRefreshTask = nil
        }
    }

    func deleteModel(for model: TranscriptionModelChoice) {
        downloadTask?.cancel()
        downloadTask = nil
        phase = .idle
        deletingModel = model

        Task { [weak self] in
            guard let self else { return }

            do {
                try await TranscriptionService.shared.deleteDownloadedModel(for: model)
                if self.phase.activeModel == model {
                    self.phase = .idle
                }
                self.deletingModel = nil
                self.refreshStatus()
            } catch {
                self.deletingModel = nil
                self.phase = .failed(model: model, message: error.localizedDescription)
                self.refreshStatus()
            }
        }
    }
}
