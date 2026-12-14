import Combine
import Foundation

// MARK: - Transcription model warmup, idle-unload, and download observation

extension ActivationStore {
    func beginTranscriptionModelWarmup() {
        Task { [weak self] in
            guard let self else { return }
            await self.transcriptionService.cancelScheduledUnload()
            try? await self.transcriptionService.prepare(model: self.preferences.transcriptionModel)
        }
    }

    func scheduleTranscriptionModelIdleUnload() {
        Task { [transcriptionService] in
            await transcriptionService.scheduleIdleUnload(
                afterNanoseconds: Self.transcriptionModelIdleUnloadDelay
            )
        }
    }

    func observeTranscriptionModelDownloadProgress(
        for model: TranscriptionModelChoice,
        sessionID: UUID
    ) -> AnyCancellable {
        syncTranscriptionModelDownloadState(for: model, phase: transcriptionModelLoadState.phase, sessionID: sessionID)
        return transcriptionModelLoadState.phasePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                self?.syncTranscriptionModelDownloadState(for: model, phase: phase, sessionID: sessionID)
            }
    }

    func isTranscriptionModelReady(_ model: TranscriptionModelChoice) -> Bool {
        switch transcriptionModelLoadState.phase {
        case .downloading(let active, _) where active == model:
            return false
        case .prewarming(let active) where active == model:
            return false
        case .ready(let loaded) where loaded == model:
            return true
        default:
            return TranscriptionService.isModelDownloaded(model)
        }
    }
}
