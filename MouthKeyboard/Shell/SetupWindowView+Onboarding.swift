import KeyboardShortcuts
import SwiftUI

// MARK: - Onboarding flow

extension SetupWindowView {
    /// The Try It Out subtitle reflects whether the speech model is still
    /// preparing, since the tryout is gated on readiness.
    var currentOnboardingSubtitle: String {
        if onboardingStep == .speechEngine, !areOnboardingModelsReady {
            return "Hang tight — getting your speech model ready. You can try it out the moment it's done."
        }
        return onboardingStep.subtitle
    }

    func isStepComplete(_ step: OnboardingStep) -> Bool {
        switch step {
        case .permissions:
            return arePermissionsGranted
        case .shortcuts, .preferences:
            return true
        case .speechEngine:
            return areOnboardingModelsReady
        }
    }

    func canResume(step: OnboardingStep) -> Bool {
        for candidate in onboardingStepSequence {
            if candidate == step {
                return true
            }

            guard isStepComplete(candidate) else {
                return false
            }
        }

        return true
    }

    func firstIncompleteOnboardingStep() -> OnboardingStep? {
        onboardingStepSequence.first(where: { !isStepComplete($0) })
    }

    func synchronizeOnboardingStepIfNeeded() {
        guard mode == .onboarding else { return }
        guard !hasInitializedOnboardingStep else { return }
        hasInitializedOnboardingStep = true

        if let resumeToken = preferences.onboardingResumeToken,
           let resumedStep = OnboardingStep.resolving(resumeToken: resumeToken),
           canResume(step: resumedStep) {
            onboardingStep = resumedStep
            return
        }

        onboardingStep = firstIncompleteOnboardingStep() ?? .speechEngine
    }

    func persistOnboardingProgress() {
        guard mode == .onboarding else { return }
        preferences.setOnboardingResumeToken(onboardingStep.rawValue)
    }

    func advanceOnboarding() {
        if onboardingStep == .speechEngine {
            guard areOnboardingModelsReady else { return }
            completeOnboarding()
            return
        }

        guard let currentIndex = onboardingStepSequence.firstIndex(of: onboardingStep) else {
            return
        }

        let nextIndex = onboardingStepSequence.index(after: currentIndex)
        guard onboardingStepSequence.indices.contains(nextIndex) else {
            return
        }

        onboardingStep = onboardingStepSequence[nextIndex]
    }

    func goBackOnboarding() {
        guard let currentIndex = onboardingStepSequence.firstIndex(of: onboardingStep),
              currentIndex > onboardingStepSequence.startIndex else {
            return
        }

        onboardingStep = onboardingStepSequence[onboardingStepSequence.index(before: currentIndex)]
    }

    var canContinueOnboarding: Bool {
        isStepComplete(onboardingStep)
    }

    @ViewBuilder
    var onboardingStepContent: some View {
        switch onboardingStep {
        case .permissions:
            onboardingPermissionsStep
        case .shortcuts:
            onboardingScrollableStep { onboardingShortcutsStep }
        case .preferences:
            onboardingScrollableStep { onboardingPreferencesStep }
        case .speechEngine:
            onboardingSpeechEngineStep
        }
    }

    /// Steps with many rows scroll instead of growing the fixed-size window.
    func onboardingScrollableStep<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.vertical) {
            content()
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Step 1 — Permissions

    var onboardingPermissionsStep: some View {
        VStack(alignment: .leading, spacing: OnboardingRowMetrics.rowSpacing) {
            onboardingMicrophoneRow
                .zIndex(isMicPriorityPickerMenuOpen ? 20 : 0)

            onboardingAccessibilityRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    var onboardingMicrophoneRow: some View {
        OnboardingFeatureCard(
            systemImage: microphonePermissionItem?.kind.systemImage ?? "mic.fill",
            title: "Microphone",
            caption: "Records only when you trigger it. Audio stays on this Mac."
        ) {
            if isMicrophoneAuthorized {
                onboardingGrantedBadge
            } else {
                Button(OnboardingPermissionGate.microphoneAction(for: microphoneStatus) == .openSettings ? "Open Settings" : "Allow") {
                    performMicrophoneAction()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("onboarding.permissions.microphone.action")
            }
        } below: {
            if isMicrophoneAuthorized {
                MicPriorityPicker(
                    preferences: preferences,
                    audioDeviceService: audioDeviceService,
                    onOpenChange: { isMicPriorityPickerMenuOpen = $0 }
                )
                .frame(maxWidth: 280, alignment: .leading)
                .zIndex(10)
            }
        }
    }

    var onboardingAccessibilityRow: some View {
        let isEnabled = OnboardingPermissionGate.isAccessibilityActionEnabled(
            microphoneAuthorized: isMicrophoneAuthorized
        )

        return OnboardingFeatureCard(
            systemImage: accessibilityPermissionItem?.kind.systemImage ?? "figure.wave",
            title: "Accessibility",
            caption: isEnabled ? "Lets Mouth Keyboard paste into other apps." : "Allow microphone first.",
            isDimmed: !isEnabled
        ) {
            if isAccessibilityAuthorized {
                onboardingGrantedBadge
            } else {
                HStack(spacing: 10) {
                    if accessibilityWaitingForGrant {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Button("Open Settings") {
                        beginAccessibilityGrantFlow()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isEnabled)
                    .accessibilityIdentifier("onboarding.permissions.accessibility.action")
                }
            }
        }
    }

    var onboardingGrantedBadge: some View {
        OnboardingStatusBadge(title: "Granted", tone: .success, systemImage: "checkmark.circle.fill")
    }

    var microphoneStatus: PermissionGrantState {
        microphonePermissionItem?.status ?? .notDetermined
    }

    /// The only place the microphone prompt is raised: a click on the Allow
    /// button (or the recovery deep-link when access was previously denied).
    func performMicrophoneAction() {
        switch OnboardingPermissionGate.microphoneAction(for: microphoneStatus) {
        case .request:
            requestPermission(.microphone)
        case .openSettings:
            openPermissionRecovery(.microphone)
        case .none:
            break
        }
    }

    /// Registers the app in the Accessibility list (or deep-links to the pane if a
    /// prior denial means the system prompt won't reappear). Only ever reached
    /// from the Open Settings click, and refused until the microphone is granted.
    func beginAccessibilityGrantFlow() {
        guard OnboardingPermissionGate.isAccessibilityActionEnabled(
            microphoneAuthorized: isMicrophoneAuthorized
        ) else {
            return
        }

        accessibilityWaitingForGrant = true
        if accessibilityPermissionItem?.status == .denied {
            openPermissionRecovery(.postEvent)
        } else {
            requestPermission(.postEvent)
        }
    }

    /// Called when both permissions flip to granted while on this step: lets the
    /// two "Granted" badges register briefly, then auto-advances so the user
    /// never has to find their way back to the window and press Continue.
    func handlePermissionsGrantedChange(_ isGranted: Bool) {
        guard mode == .onboarding, onboardingStep == .permissions else { return }
        guard isGranted, permissionsAdvanceTask == nil else { return }

        accessibilityWaitingForGrant = false
        permissionsAdvanceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            permissionsAdvanceTask = nil
            advanceOnboarding()
        }
    }

    // MARK: Step 2 — Shortcuts

    var onboardingShortcutsStep: some View {
        _ = keyboardShortcutChangeNonce

        return VStack(alignment: .leading, spacing: OnboardingRowMetrics.rowSpacing) {
            onboardingShortcutRow(systemImage: "record.circle", title: "Start recording") {
                ForEach(ShortcutBindingSlot.allCases, id: \.self) { slot in
                    onboardingTapRecorder(slot, action: .startRecording)
                }
            }

            onboardingShortcutRow(systemImage: "stop.circle", title: "Stop recording") {
                ForEach(ShortcutBindingSlot.allCases, id: \.self) { slot in
                    onboardingTapRecorder(slot, action: .stopRecording)
                }
            }

            onboardingShortcutRow(systemImage: "hand.tap", title: "Hold to record") {
                KeyboardShortcutsRow(preferences: preferences, showsLabel: false)
            }

            onboardingShortcutRow(
                systemImage: "arrow.counterclockwise.circle",
                title: "Restart recording",
                caption: "Only while recording"
            ) {
                RestartShortcutRecorder(
                    preferences: preferences,
                    onShortcutChanged: onTapShortcutChanged
                )
            }

            onboardingShortcutRow(
                systemImage: "camera.viewfinder",
                title: "Take screenshot",
                caption: "Only while recording"
            ) {
                ScreenshotShortcutRecorder(
                    preferences: preferences,
                    onShortcutChanged: onTapShortcutChanged
                )
            }
        }
        .accessibilityIdentifier("onboarding.shortcuts")
    }

    /// One fixed-height, single-line shortcut row. Recorders sit left-aligned
    /// after the fixed leading column, so first boxes line up across rows.
    func onboardingShortcutRow<Recorders: View>(
        systemImage: String,
        title: String,
        caption: String? = nil,
        @ViewBuilder recorders: () -> Recorders
    ) -> some View {
        OnboardingFeatureCard(
            systemImage: systemImage,
            title: title,
            caption: caption,
            compactHeight: OnboardingRowMetrics.compactRowHeight
        ) {
            HStack(spacing: 12) {
                recorders()
            }
        }
    }

    func onboardingTapRecorder(_ slot: ShortcutBindingSlot, action: MouseButtonShortcutAction) -> some View {
        let isStart = action == .startRecording
        let name: KeyboardShortcuts.Name
        let accessibilityID: String
        switch slot {
        case .primary:
            name = isStart ? .activate : .stopSession
            accessibilityID = isStart ? "setupWindow.activate.recorder" : "setupWindow.stopSession.recorder"
        case .secondary:
            name = isStart ? .activateAlt : .stopSessionAlt
            accessibilityID = isStart ? "setupWindow.activateAlt.recorder" : "setupWindow.stopSessionAlt.recorder"
        case .tertiary:
            name = isStart ? .activateTertiary : .stopSessionTertiary
            accessibilityID = isStart ? "setupWindow.activateTertiary.recorder" : "setupWindow.stopSessionTertiary.recorder"
        }

        return TapShortcutSlotRecorder(
            slot: slot,
            name: name,
            preferences: preferences,
            mouseAction: action,
            mouseBindings: isStart ? preferences.startMouseButtonBindings : preferences.stopMouseButtonBindings,
            accessibilityID: accessibilityID,
            onShortcutChanged: onTapShortcutChanged
        )
    }

    // MARK: Step 3 — Preferences

    var onboardingPreferencesStep: some View {
        VStack(alignment: .leading, spacing: OnboardingRowMetrics.rowSpacing) {
            HStack(alignment: .top, spacing: OnboardingRowMetrics.rowSpacing) {
                OnboardingFeatureCard(
                    systemImage: "rectangle.inset.filled.and.person.filled",
                    title: "Pill position",
                    insetsBelow: false,
                    fillsHeight: true,
                    trailing: { EmptyView() },
                    below: {
                        HStack(spacing: 16) {
                            PillPositionPickerRow(
                                selection: recordingPillPositionBinding,
                                onHoverChange: updatePillPositionPreview
                            )

                            OnboardingPillPreview(position: preferences.recordingPillPosition)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                )

                OnboardingFeatureCard(
                    systemImage: "text.book.closed",
                    title: "Vocabulary",
                    caption: "Pick your roles so jargon and brand names are spelled right.",
                    insetsBelow: false,
                    fillsHeight: true,
                    trailing: { EmptyView() },
                    below: {
                        FlowLayout(spacing: 8) {
                            ForEach(ReplacementPackCatalog.roles) { pack in
                                VocabularyPackPill(
                                    pack: pack,
                                    isOn: preferences.isPackEnabled(pack.id),
                                    onToggle: {
                                        preferences.setPack(pack, enabled: !preferences.isPackEnabled(pack.id))
                                    }
                                )
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                )
            }
            .fixedSize(horizontal: false, vertical: true)

            OnboardingFeatureCard(
                systemImage: "clock.arrow.circlepath",
                title: "Save transcript history",
                caption: "Stays on this Mac."
            ) {
                Toggle("Save transcript history", isOn: historyEnabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("onboarding.saving.historyToggle")
            }

            OnboardingFeatureCard(
                systemImage: "note.text",
                title: "Save notes as Markdown files"
            ) {
                Toggle("Save notes as Markdown files", isOn: noteSavingEnabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("onboarding.saving.notesToggle")
            } below: {
                if preferences.noteSavingEnabled {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)

                        Text(
                            (preferences.assistantNoteConfiguration.resolvedFolderPath as NSString)
                                .abbreviatingWithTildeInPath
                        )
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("onboarding.saving.notesFolderPath")

                        Spacer(minLength: 8)

                        Button("Browse…", action: chooseAssistantNoteFolder)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityIdentifier("onboarding.saving.notesBrowse")
                    }
                }
            }
        }
        .accessibilityIdentifier("onboarding.preferences")
    }

    // MARK: Step 4 — Try It Out

    var onboardingSpeechEngineStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            tryoutTopBar

            Divider().opacity(0.35)

            onboardingTryoutSection

            if areOnboardingModelsReady {
                Divider().opacity(0.35)
                tryoutNavigationBar
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: SettingsLayoutMetrics.cardCornerRadius, style: .continuous)
                .fill(SetupColorPalette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SettingsLayoutMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(SetupColorPalette.cardBorder, lineWidth: 1)
        )
    }

    var onboardingBody: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .center, spacing: 16) {
                    Button {
                        goBackOnboarding()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(onboardingStep == onboardingStepSequence.first ? .clear : .secondary)
                    .disabled(onboardingStep == onboardingStepSequence.first)

                    Spacer()

                    Text("Step \(onboardingStepIndex) of \(onboardingStepSequence.count)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .overlay {
                    OnboardingProgressDots(steps: onboardingStepSequence, currentStep: onboardingStep)
                }

                VStack(alignment: .center, spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.16))
                            .frame(width: 56, height: 56)

                        Image(systemName: onboardingStep.symbolName)
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .center, spacing: 8) {
                        Text(onboardingStep.title)
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity, alignment: .center)

                        Text(currentOnboardingSubtitle)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 660)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }

                onboardingStepContent
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            HStack(alignment: .center, spacing: 16) {
                Spacer()

                Button("Quit App") {
                    NSApp.terminate(nil)
                }
                .foregroundStyle(.red)

                Button(onboardingStep.continueTitle) {
                    advanceOnboarding()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canContinueOnboarding)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .background(SetupColorPalette.appBackground)
        }
    }
}
