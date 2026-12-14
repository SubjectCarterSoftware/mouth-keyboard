import AppKit
import SwiftUI

/// The assistant block of the settings screen: pick a signed-in command-line agent,
/// its model, thinking level and access, and see (or edit) the exact command.
struct AssistantCLISettingsSectionView: View {
    @ObservedObject var preferences: ShellPreferences
    @ObservedObject var viewModel: AssistantCLISettingsViewModel

    @State private var isInstructionsExpanded = false

    private var config: AssistantCLIConfig { preferences.assistantCLIConfig }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            cliList
            modelRow
            thinkingRow
            accessRows
            commandBlock
            instructionsDisclosure
            testRow
        }
        .task {
            await viewModel.refreshInstalled()
            viewModel.loadModels(force: false)
        }
        .accessibilityIdentifier("assistantCLI.section")
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Assistant CLI")
                .font(.body)

            Spacer()

            Text("Rewrites and assistant requests go to a command-line agent you're already signed in to.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    // MARK: - 1. CLI list

    private var cliList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(AssistantCLI.allCases) { cli in
                cliRow(cli)
            }
        }
    }

    @ViewBuilder
    private func cliRow(_ cli: AssistantCLI) -> some View {
        let isSelected = config.cli == cli
        let path = viewModel.installedPaths[cli]
        let isInstalled = path != nil
        let detail: String = {
            if let path { return path }
            return viewModel.hasCheckedInstalled ? "Not installed" : "Checking…"
        }()

        Button {
            viewModel.selectCLI(cli)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSelected && isInstalled ? Color.accentColor : .secondary)

                Text(cli.displayName)
                    .foregroundStyle(isInstalled ? .primary : .secondary)

                Spacer(minLength: 12)

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .contentShape(Rectangle())
            .opacity(isInstalled || !viewModel.hasCheckedInstalled ? 1.0 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!isInstalled)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    isInstalled
                        ? (isSelected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.04))
                        : Color.primary.opacity(0.025)
                )
        )
        .accessibilityIdentifier("assistantCLI.\(cli.rawValue)")
    }

    // MARK: - 2. Model

    private var modelRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            SetupFieldRow(title: "Model") {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { viewModel.modelPickerSelection },
                        set: { viewModel.selectModel(tag: $0) }
                    )) {
                        Text("CLI default").tag("")
                        ForEach(viewModel.modelOptions) { option in
                            Text(option.displayName).tag(option.id)
                        }
                        if !config.model.isEmpty,
                           !viewModel.isCustomModelSelected,
                           !viewModel.modelOptions.contains(where: { $0.id == config.model }) {
                            Text(config.model).tag(config.model)
                        }
                        Divider()
                        Text("Custom…").tag(AssistantCLISettingsViewModel.customModelTag)
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                    .accessibilityIdentifier("assistantCLI.modelPicker")

                    if viewModel.isLoadingModels {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading models…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Refresh") {
                            viewModel.loadModels(force: true)
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("assistantCLI.refreshModels")
                    }

                    Spacer(minLength: 0)
                }
            }

            if viewModel.isCustomModelSelected {
                SetupFieldRow(title: "") {
                    TextField("Model ID", text: Binding(
                        get: { config.model },
                        set: { viewModel.setModel($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: 320)
                    .accessibilityIdentifier("assistantCLI.customModelField")
                }
            }

            if let note = viewModel.modelListNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.leading, SetupSectionMetrics.rowLabelWidth + 16 + SetupSectionMetrics.rowIndent)
                    .accessibilityIdentifier("assistantCLI.modelListNote")
            }
        }
    }

    // MARK: - 3. Thinking

    private var thinkingRow: some View {
        SetupFieldRow(title: "Thinking") {
            Picker("", selection: Binding(
                get: { config.effort },
                set: { viewModel.setEffort($0) }
            )) {
                ForEach(viewModel.effortChoices, id: \.self) { level in
                    Text(level).tag(level)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 160, alignment: .leading)
            .accessibilityIdentifier("assistantCLI.effortPicker")
        }
    }

    // MARK: - 4. Access

    private var accessRows: some View {
        SetupFieldRow(title: "Access", alignment: .top) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(AssistantCLIAccess.allCases) { access in
                    Button {
                        viewModel.setAccess(access)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: config.access == access ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(config.access == access ? Color.accentColor : .secondary)
                            Text(access.title)
                                .multilineTextAlignment(.leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("assistantCLI.access.\(access.rawValue)")
                }

                if let note = viewModel.accessNote {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("assistantCLI.accessNote")
                }
            }
        }
    }

    // MARK: - 5. Command

    private var commandBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Command")
                    .font(.body)

                if viewModel.isCommandEdited {
                    Text("Edited")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.25)))
                        .foregroundStyle(Color.orange)
                        .accessibilityIdentifier("assistantCLI.editedBadge")

                    Button("Reset") {
                        viewModel.resetCommand()
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("assistantCLI.resetCommand")
                }

                Spacer()
            }

            TextEditor(text: Binding(
                get: { viewModel.commandText },
                set: { viewModel.setCommandText($0) }
            ))
            .font(.system(.callout, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minHeight: 96)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(SetupColorPalette.raisedControlBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(SetupColorPalette.controlBorder, lineWidth: 0.75)
            )
            .accessibilityIdentifier("assistantCLI.commandEditor")

            Text("Your text and the instructions are sent on standard input.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 6. Instructions

    private var instructionsDisclosure: some View {
        DisclosureGroup(isExpanded: $isInstructionsExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    Text(viewModel.instructionsText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 220)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(SetupColorPalette.raisedControlBackground)
                )
                .accessibilityIdentifier("assistantCLI.instructionsText")

                HStack {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(viewModel.instructionsText, forType: .string)
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("assistantCLI.copyInstructions")

                    Spacer()
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Instructions sent with every request")
                .font(.body)
        }
        .accessibilityIdentifier("assistantCLI.instructionsDisclosure")
    }

    // MARK: - 7. Test

    private var testRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("Test") {
                    viewModel.runTest()
                }
                .disabled(viewModel.testState == .running)
                .accessibilityIdentifier("assistantCLI.test")

                if viewModel.testState == .running {
                    ProgressView()
                        .controlSize(.small)
                    Text("Running a sample rewrite…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            switch viewModel.testState {
            case .idle, .running:
                EmptyView()
            case .success(let text, let seconds):
                VStack(alignment: .leading, spacing: 4) {
                    Text(text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(format: "Done in %.1f s", seconds))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.green.opacity(0.10))
                )
                .accessibilityIdentifier("assistantCLI.testResult")
            case .failure(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("assistantCLI.testError")
            }
        }
    }
}
