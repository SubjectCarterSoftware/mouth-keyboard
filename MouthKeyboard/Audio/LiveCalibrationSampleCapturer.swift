import Foundation

@MainActor
final class LiveCalibrationSampleCapturer {
    private let capture: AudioCaptureService
    private let transcription: any SpeechTranscribing

    init(
        capture: AudioCaptureService = .shared,
        transcription: any SpeechTranscribing = TranscriptionService.shared
    ) {
        self.capture = capture
        self.transcription = transcription
    }

    func captureTranscript() async throws -> String? {
        let accumulator = AudioBufferAccumulator()
        let levelMonitor = AudioLevelMonitor()

        do {
            try capture.start(levelMonitor: levelMonitor, bufferReceiver: accumulator)
        } catch AudioCaptureError.captureBusy {
            throw AudioCaptureError.captureBusy
        } catch {
            return nil
        }

        var manuallyStopped = false
        do {
            try await Task.sleep(for: .seconds(3))
        } catch is CancellationError {
            manuallyStopped = true
        }

        capture.stop()

        let samples: [Float]
        do {
            samples = try accumulator.convertToTranscriptionFormat()
        } catch AudioBufferAccumulatorError.emptyBuffers {
            return nil
        } catch {
            return nil
        }

        if manuallyStopped {
            let transcriptionRef = transcription
            return await Task.detached {
                try? await transcriptionRef.transcribe(samples: samples)
            }.value
        }

        do {
            return try await transcription.transcribe(samples: samples)
        } catch TranscriptionError.noSpeechDetected {
            return nil
        } catch {
            return nil
        }
    }
}
