import XCTest
@testable import MouthKeyboard

// MARK: - Mock

final class MockTranscriber: SpeechTranscribing, @unchecked Sendable {
    var resultToReturn: String = "hello world"
    var errorToThrow: Error? = nil

    func transcribe(samples: [Float]) async throws -> String {
        if let error = errorToThrow {
            throw error
        }
        return resultToReturn
    }
}

// MARK: - Tests

final class TranscriptionServiceTests: XCTestCase {
    func testMockReturnsExpectedText() async throws {
        let mock = MockTranscriber()
        mock.resultToReturn = "unit test text"
        let result = try await mock.transcribe(samples: [0.1, 0.2])
        XCTAssertEqual(result, "unit test text")
    }

    func testMockThrowsNoSpeechDetectedForEmptyResult() async throws {
        let mock = MockTranscriber()
        mock.errorToThrow = TranscriptionError.noSpeechDetected
        do {
            _ = try await mock.transcribe(samples: [0.0])
            XCTFail("Expected noSpeechDetected to be thrown")
        } catch TranscriptionError.noSpeechDetected {
            // expected
        }
    }

    func testTranscriptionErrorCasesHaveDescriptions() {
        let errors: [TranscriptionError] = [
            .modelLoadFailed,
            .noModel,
            .inferenceFailed,
            .noSpeechDetected
        ]
        for error in errors {
            XCTAssertFalse(error.errorDescription?.isEmpty ?? true,
                           "\(error) should have a non-empty errorDescription")
        }
    }

    func testTranscriptionServiceThrowsNoModelBeforePrepare() async throws {
        let service = TranscriptionService()
        do {
            _ = try await service.transcribe(samples: [0.1, 0.2])
            XCTFail("Expected noModel to be thrown")
        } catch TranscriptionError.noModel {
            // expected
        }
    }

    func testConcurrentPrepareRequestsShareInflightLoadTask() async throws {
        let loadCounter = CallCounter()
        let service = makeService(
            loader: { _, _ in
                await loadCounter.increment()
                try await Task.sleep(nanoseconds: 50_000_000)
                return .init()
            }
        )

        async let first: Void = service.prepare(model: .parakeetV2)
        async let second: Void = service.prepare(model: .parakeetV2)
        _ = try await (first, second)

        let count = await loadCounter.value()
        XCTAssertEqual(count, 1)
    }

    func testDownloadFilesAndPrepareShareInflightDownloadTask() async throws {
        let downloadCounter = CallCounter()
        let loadCounter = CallCounter()
        let modelDirectory = URL(fileURLWithPath: "/tmp/TranscriptionServiceTests.shared-download")
        let service = makeService(
            loader: { _, _ in
                await loadCounter.increment()
                return .init()
            },
            fileDownloader: { _, progressHandler in
                await downloadCounter.increment()
                let progress = Progress(totalUnitCount: 1)
                progress.completedUnitCount = 0
                progressHandler(progress)
                try await Task.sleep(nanoseconds: 50_000_000)
                progress.completedUnitCount = 1
                progressHandler(progress)
                return modelDirectory
            }
        )

        async let backgroundDownload: URL = service.downloadFiles(for: .parakeetV2)
        try await Task.sleep(nanoseconds: 20_000_000)
        async let prepare: Void = service.prepare(model: .parakeetV2)
        _ = try await (backgroundDownload, prepare)

        let downloadCount = await downloadCounter.value()
        let loadCount = await loadCounter.value()
        XCTAssertEqual(downloadCount, 1)
        XCTAssertEqual(loadCount, 1)
    }

    func testUnloadClearsCachedModelAndForcesReloadOnNextPrepare() async throws {
        let loadCounter = CallCounter()
        let service = makeService(
            loader: { _, _ in
                await loadCounter.increment()
                return .init()
            }
        )

        try await service.prepare(model: .parakeetV2)
        await service.unload()
        try await service.prepare(model: .parakeetV2)

        let count = await loadCounter.value()
        XCTAssertEqual(count, 2)
    }

    func testScheduledIdleUnloadClearsCachedModelAfterDelay() async throws {
        let loadCounter = CallCounter()
        let service = makeService(
            loader: { _, _ in
                await loadCounter.increment()
                return .init()
            }
        )

        try await service.prepare(model: .parakeetV2)
        await service.scheduleIdleUnload(afterNanoseconds: 20_000_000)
        try await Task.sleep(nanoseconds: 60_000_000)
        try await service.prepare(model: .parakeetV2)

        let count = await loadCounter.value()
        XCTAssertEqual(count, 2)
    }

    func testDownloadedModelDetectionReturnsTrueWhenDirectoryHasRequiredArtifacts() throws {
        let fileManager = FileManager.default
        let baseURL = fileManager.temporaryDirectory
            .appendingPathComponent("TranscriptionServiceTests.Downloaded.\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: baseURL) }
        let modelDirectory = TranscriptionService.downloadedModelDirectory(for: .parakeetV2, baseURL: baseURL)
        try createCompleteModelArtifacts(in: modelDirectory, fileManager: fileManager)

        XCTAssertTrue(TranscriptionService.isModelDownloaded(.parakeetV2, baseURL: baseURL, fileManager: fileManager))
    }

    func testDownloadedModelDetectionReturnsFalseWhenArtifactsAreIncomplete() throws {
        let fileManager = FileManager.default
        let baseURL = fileManager.temporaryDirectory
            .appendingPathComponent("TranscriptionServiceTests.Incomplete.\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: baseURL) }
        let modelDirectory = TranscriptionService.downloadedModelDirectory(for: .parakeetV2, baseURL: baseURL)
        try createCompleteModelArtifacts(in: modelDirectory, fileManager: fileManager)
        try fileManager.removeItem(at: modelDirectory.appendingPathComponent("parakeet_vocab.json"))

        XCTAssertFalse(TranscriptionService.isModelDownloaded(.parakeetV2, baseURL: baseURL, fileManager: fileManager))
    }

    func testDownloadedModelDetectionReturnsFalseWhenNothingIsDownloaded() {
        let baseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TranscriptionServiceTests.Empty.\(UUID().uuidString)", isDirectory: true)

        XCTAssertFalse(TranscriptionService.isModelDownloaded(.parakeetV2, baseURL: baseURL))
    }

    func testDeleteDownloadedModelFilesRemovesModelDirectoryOnly() throws {
        let fileManager = FileManager.default
        let baseURL = fileManager.temporaryDirectory
            .appendingPathComponent("TranscriptionServiceTests.Delete.\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: baseURL) }
        let modelDirectory = TranscriptionService.downloadedModelDirectory(for: .parakeetV2, baseURL: baseURL)
        let siblingDirectory = baseURL.appendingPathComponent("unrelated", isDirectory: true)
        try createCompleteModelArtifacts(in: modelDirectory, fileManager: fileManager)
        try fileManager.createDirectory(at: siblingDirectory, withIntermediateDirectories: true)

        try TranscriptionService.deleteDownloadedModelFiles(for: .parakeetV2, baseURL: baseURL, fileManager: fileManager)

        XCTAssertFalse(fileManager.fileExists(atPath: modelDirectory.path))
        XCTAssertTrue(fileManager.fileExists(atPath: siblingDirectory.path))
    }

    func testDeleteIncompleteDownloadedModelFilesIfNeededRemovesInvalidDirectory() throws {
        let fileManager = FileManager.default
        let baseURL = fileManager.temporaryDirectory
            .appendingPathComponent("TranscriptionServiceTests.PruneIncomplete.\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: baseURL) }
        let modelDirectory = TranscriptionService.downloadedModelDirectory(for: .parakeetV2, baseURL: baseURL)
        try createCompleteModelArtifacts(in: modelDirectory, fileManager: fileManager)
        try fileManager.removeItem(
            at: modelDirectory
                .appendingPathComponent("Encoder.mlmodelc", isDirectory: true)
                .appendingPathComponent("weights", isDirectory: true)
                .appendingPathComponent("weight.bin", isDirectory: false)
        )

        try TranscriptionService.deleteIncompleteDownloadedModelFilesIfNeeded(
            for: .parakeetV2,
            baseURL: baseURL,
            fileManager: fileManager
        )

        XCTAssertFalse(fileManager.fileExists(atPath: modelDirectory.path))
    }

    func testDeleteDownloadedModelUnloadsLoadedModelAndRemovesFilesViaService() async throws {
        let unloadCounter = CallCounter()
        let service = makeService(unloader: { _ in await unloadCounter.increment() })
        try await service.prepare(model: .parakeetV2)

        try await service.deleteDownloadedModel(for: .parakeetV2)

        let unloadCount = await unloadCounter.value()
        let loaded = await service.loadedModelChoice()
        XCTAssertEqual(unloadCount, 1)
        XCTAssertNil(loaded)
    }

    func testLoaderFailureIsMappedToModelLoadFailed() async {
        struct LoaderFailure: Error {}
        let service = makeService(loader: { _, _ in throw LoaderFailure() })

        do {
            try await service.prepare(model: .parakeetV2)
            XCTFail("Expected modelLoadFailed")
        } catch TranscriptionError.modelLoadFailed {
            // expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTranscribeUsesInjectedTranscriberAfterPrepare() async throws {
        let service = makeService(transcriber: { _, samples in "samples:\(samples.count)" })
        try await service.prepare(model: .parakeetV2)

        let text = try await service.transcribe(samples: [0.1, 0.2, 0.3])

        XCTAssertEqual(text, "samples:3")
    }

    func testErrorDescriptionsDoNotNameAnEngine() {
        let errors: [TranscriptionError] = [.modelLoadFailed, .noModel, .inferenceFailed, .noSpeechDetected]
        for error in errors {
            XCTAssertFalse(error.errorDescription?.lowercased().contains("whisper") ?? false)
        }
    }

    // MARK: - Model choice / legacy preference migration

    func testEveryLegacyStoredValueResolvesToParakeet() {
        for legacy in ["base.en", "small.en", "medium.en", "large-v3-turbo", "something-unknown", ""] {
            XCTAssertEqual(TranscriptionModelChoice.resolvedStoredValue(legacy), .parakeetV2, legacy)
        }
        XCTAssertEqual(
            TranscriptionModelChoice.resolvedStoredValue(TranscriptionModelChoice.parakeetV2.rawValue),
            .parakeetV2
        )
        XCTAssertNil(TranscriptionModelChoice.resolvedStoredValue(nil))
        XCTAssertEqual(TranscriptionModelChoice.recommendedForHardware(), .parakeetV2)
    }

    private func makeService(
        loader: @escaping TranscriptionService.Loader = { _, _ in .init() },
        fileDownloader: TranscriptionService.FileDownloader? = nil,
        transcriber: @escaping TranscriptionService.Transcriber = { _, _ in "ok" },
        unloader: @escaping TranscriptionService.Unloader = { _ in }
    ) -> TranscriptionService {
        TranscriptionService(
            modelsBaseURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("TranscriptionServiceTests.Service.\(UUID().uuidString)", isDirectory: true),
            loader: loader,
            fileDownloader: fileDownloader,
            transcriber: transcriber,
            unloader: unloader
        )
    }

    private func createCompleteModelArtifacts(in modelDirectory: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: modelDirectory, withIntermediateDirectories: true)
        for artifact in ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", "JointDecision.mlmodelc"] {
            let artifactDirectory = modelDirectory.appendingPathComponent(artifact, isDirectory: true)
            try fileManager.createDirectory(
                at: artifactDirectory.appendingPathComponent("weights", isDirectory: true),
                withIntermediateDirectories: true
            )
            for file in ["coremldata.bin", "metadata.json", "weights/weight.bin"] {
                let fileURL = artifactDirectory.appendingPathComponent(file, isDirectory: false)
                XCTAssertTrue(fileManager.createFile(atPath: fileURL.path, contents: Data([0x0])))
            }
            // FluidAudio treats a bundle as load-ready only when model.mil ends
            // with `}` and every `@model_path/` file it names is non-empty.
            let program = "program(1.0)\n{\n  weights = \"@model_path/weights/weight.bin\"\n}\n"
            XCTAssertTrue(fileManager.createFile(
                atPath: artifactDirectory.appendingPathComponent("model.mil").path,
                contents: Data(program.utf8)
            ))
        }
        let vocabURL = modelDirectory.appendingPathComponent("parakeet_vocab.json", isDirectory: false)
        XCTAssertTrue(fileManager.createFile(atPath: vocabURL.path, contents: Data("{}".utf8)))
    }
}

private actor CallCounter {
    private var count = 0

    func increment() {
        count += 1
    }

    func value() -> Int {
        count
    }
}
