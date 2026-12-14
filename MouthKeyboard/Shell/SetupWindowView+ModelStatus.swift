import SwiftUI

// MARK: - Speech model status / selection rows

extension SetupWindowView {
    func transcriptionModelDetailText(
        for model: TranscriptionModelChoice,
        status: TranscriptionModelLoadState.ModelStatus
    ) -> String {
        var details = [model.detailSummary]

        if status.isDownloading {
            if let progress = transcriptionModelLoadState.phase.downloadProgress,
               transcriptionModelLoadState.phase.activeModel == model {
                details.append("Downloading " + model.downloadProgressText(fraction: progress))
            } else {
                details.append("Downloading")
            }
        } else if status.isPrewarming {
            details.append("Loading")
        } else if status.isDeleting {
            details.append("Deleting")
        } else if status.isLoading {
            details.append("Loading")
        } else if status.isWarm {
            details.append("Warm")
        } else if status.isDownloaded {
            details.append("Cold")
        } else {
            details.append("Not Downloaded")
        }

        return details.joined(separator: " · ")
    }

    @ViewBuilder
    func transcriptionModelActionView(
        for model: TranscriptionModelChoice,
        status: TranscriptionModelLoadState.ModelStatus
    ) -> some View {
        if status.isDownloading,
           transcriptionModelLoadState.phase.activeModel == model,
           let progress = transcriptionModelLoadState.phase.downloadProgress {
            Text("\(Int(progress * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 44, alignment: .trailing)
        } else if status.isDownloading || status.isDeleting || status.isLoading || status.isPrewarming {
            // Download progress is indeterminate when the engine reports none.
            ProgressView()
                .controlSize(.small)
                .frame(width: 20, height: 20)
        } else {
            let isDownloaded = status.isDownloaded
            Button {
                if isDownloaded {
                    transcriptionModelLoadState.deleteModel(for: model)
                } else {
                    transcriptionModelLoadState.startDownload(for: model)
                }
            } label: {
                Image(systemName: isDownloaded ? "trash" : "arrow.down.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(isDownloaded ? Color.red : Color.accentColor)
            }
            .buttonStyle(.borderless)
            .disabled(isAnyTranscriptionTransferInFlight)
            .help(isDownloaded ? "Delete downloaded model" : "Download model")
            .accessibilityIdentifier("transcriptionModel.\(model.rawValue).action")
        }
    }

    /// The single transcription model has nothing to pick, so the row only shows
    /// its status and the download / delete control.
    @ViewBuilder
    func transcriptionModelRow(for model: TranscriptionModelChoice) -> some View {
        let status = transcriptionModelLoadState.status(for: model)

        HStack(alignment: .center, spacing: 12) {
            Text(model.displayName)

            Spacer(minLength: 12)

            Text(transcriptionModelDetailText(for: model, status: status))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            transcriptionModelActionView(for: model, status: status)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .accessibilityIdentifier("transcriptionModel.\(model.rawValue)")
    }

    @ViewBuilder
    var speechModelStatusContent: some View {
        if case .downloading(let model, let progress) = transcriptionModelLoadState.phase,
           model == preferences.transcriptionModel {
            ModelDownloadStatusRow(
                title: "Preparing speech model",
                message: "\(model.displayName) is downloading in the background and will be ready for first use when complete.",
                progress: progress,
                detail: progress.map { model.downloadProgressText(fraction: $0) }
            )
            .accessibilityIdentifier("setupWindow.setupStatus.transcriptionDownload")
        } else if case .prewarming(let model) = transcriptionModelLoadState.phase,
                  model == preferences.transcriptionModel {
            ModelDownloadStatusRow(
                title: "Loading speech model",
                message: "\(model.displayName) is being compiled for your hardware. This only happens once.",
                progress: nil
            )
            .accessibilityIdentifier("setupWindow.setupStatus.transcriptionPrewarm")
        } else if !speechEngineStatus.isDownloaded && !transcriptionModelLoadState.phase.isTransferInFlight {
            ModelDownloadStatusRow(
                title: "Speech transcription model",
                message: "\(preferences.transcriptionModel.displayName) is queued for download.",
                progress: nil
            )
            .accessibilityIdentifier("setupWindow.setupStatus.transcriptionQueued")
        }
    }

    @ViewBuilder
    var setupModelStatusContent: some View {
        speechModelStatusContent
    }
}
