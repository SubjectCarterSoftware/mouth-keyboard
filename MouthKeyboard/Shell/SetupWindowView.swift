import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

struct SectionOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: [SettingsSection: CGFloat] = [:]

    static func reduce(value: inout [SettingsSection: CGFloat], nextValue: () -> [SettingsSection: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}


enum SetupWindowMetrics {
    static let width: CGFloat = 920
    static let collapsedHeight: CGFloat = 780
}

enum CloudConnectionTestResult: Equatable {
    case success(String)
    case failed(String)
}

enum CloudSettingsSaveResult: Equatable {
    case success(String)
    case failed(String)
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case shortcuts
    case assistant
    case replacements
    case notes
    case history
    case permissions
    case advanced

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .general:
            return "General"
        case .assistant:
            return "Assistant"
        case .notes:
            return "Note Saving"
        case .replacements:
            return "Word Replacements"
        case .shortcuts:
            return "Hotkeys"
        case .history:
            return "Historical Transcripts"
        case .permissions:
            return "System Permissions"
        case .advanced:
            return "Advanced"
        }
    }

    var sidebarTitle: String {
        switch self {
        case .replacements:
            return "Word Replacements"
        case .notes:
            return "Note Saving"
        case .shortcuts:
            return "Hotkeys"
        case .history:
            return "Historical Transcripts"
        case .permissions:
            return "System Permissions"
        default:
            return title
        }
    }
}

enum SetupWindowMode: Equatable {
    case settings
    case onboarding
}

enum OnboardingStep: String, CaseIterable, Identifiable {
    // Order drives the onboarding flow (via CaseIterable): permissions first
    // (microphone, then accessibility), then recording shortcuts (including the
    // optional screenshot key), then optional preferences (pill position,
    // vocabulary, transcripts & notes), followed by the Try It Out payoff.
    case permissions
    case shortcuts
    case preferences
    case speechEngine

    var id: String {
        rawValue
    }

    /// Maps a persisted resume token to a step. Tokens written by the earlier
    /// eight-step flow fold into the nearest step of the current flow.
    static func resolving(resumeToken: String) -> OnboardingStep? {
        switch resumeToken {
        case "microphone", "accessibility":
            return .permissions
        case "screenshots":
            return .shortcuts
        case "pillPosition", "vocabularyPacks", "saving":
            return .preferences
        default:
            return OnboardingStep(rawValue: resumeToken)
        }
    }

    var title: String {
        switch self {
        case .permissions:
            return "Permissions"
        case .shortcuts:
            return "Shortcuts"
        case .preferences:
            return "Preferences"
        case .speechEngine:
            return "Try It Out"
        }
    }

    var subtitle: String {
        switch self {
        case .permissions:
            return "Mouth Keyboard needs these two to hear you and type for you."
        case .shortcuts:
            return "Set the keys you'll use while recording."
        case .preferences:
            return "All optional. You can change these any time in Settings."
        case .speechEngine:
            return "Take Mouth Keyboard for a quick spin — just hold your key and speak."
        }
    }

    var continueTitle: String {
        switch self {
        case .speechEngine:
            return "Finish Setup"
        default:
            return "Continue"
        }
    }

    var symbolName: String {
        switch self {
        case .permissions:
            return "lock.shield.fill"
        case .shortcuts:
            return "command"
        case .preferences:
            return "slider.horizontal.3"
        case .speechEngine:
            return "mic.fill"
        }
    }
}

enum SettingsLayoutMetrics {
    static let sidebarWidth: CGFloat = 172
    static let contentSpacing: CGFloat = 18
    static let cardCornerRadius: CGFloat = 18
    static let shortcutRecorderWidth: CGFloat = 130
    static let shortcutRecorderHeight: CGFloat = 30
}

enum SetupColorPalette {
    static let appBackground = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let cardBackground = Color(red: 0.15, green: 0.16, blue: 0.18)
    static let raisedControlBackground = Color(red: 0.20, green: 0.21, blue: 0.23)
    static let cardBorder = Color.white.opacity(0.10)
    static let controlBorder = Color.white.opacity(0.14)
}

// MARK: - Shared shortcut recorder visual field

// MARK: - Key combo recorder (Start / Stop shortcuts)

// MARK: - Hold-key recorder (modifier-only keys allowed)

enum SetupSectionMetrics {
    static let rowLabelWidth: CGFloat = 150
    static let rowIndent: CGFloat = 4
}

struct SetupWindowView: View {
    @ObservedObject var preferences: ShellPreferences
    @ObservedObject var readinessStore: ReadinessStore
    let mode: SetupWindowMode
    @ObservedObject var transcriptionModelLoadState = TranscriptionModelLoadState.shared
    @ObservedObject var activationStore = ActivationStore.shared
    @ObservedObject var audioDeviceService = AudioDeviceService.shared
    @StateObject var assistantSettingsViewModel: AIAssistantSettingsViewModel
    @State var isAdvancedSettingsExpanded = false
    @StateObject var assistantCLIViewModel: AssistantCLISettingsViewModel
    @State var activeSection: SettingsSection? = .general
    @State var isProgrammaticScroll = false
    @State var sectionTrackingThrottleTask: Task<Void, Never>?
    @State var pendingSectionOffsets: [SettingsSection: CGFloat]?
    @State var flashedSection: SettingsSection?
    @State var flashNonce: Int = 0
    @State var keyboardShortcutChangeNonce: Int = 0
    @State var isShowingAssistantSystemPromptEditor = false
    @State var isShowingClearAllReplacementsConfirmation = false
    @State var scheduledFlashTask: Task<Void, Never>?
    @State var onboardingStep: OnboardingStep = .permissions
    @State var hasInitializedOnboardingStep = false
    @State var isMicPriorityPickerMenuOpen = false
    @State var tryoutStep: Int = 0
    @State var tryoutMaxReachedStep: Int = 0
    @State var tryoutBoxText: String = ""
    @State var didCopyTryoutSample: Bool = false
    @State var tryoutAdvanceTask: Task<Void, Never>?
    @FocusState var isTryoutBoxFocused: Bool
    @State var accessibilityWaitingForGrant = false
    @State var permissionsAdvanceTask: Task<Void, Never>?
    @StateObject var historyVM: HistorySettingsViewModel
    @State var isShowingClearHistoryConfirmation = false
    let updatePillPositionPreview: (RecordingPillPosition?) -> Void
    let dismissWindow: () -> Void
    let openGuide: () -> Void
    let completeOnboarding: () -> Void

    var rewriteSystemPromptBinding: Binding<String> {
        Binding(
            get: {
                preferences.rewriteSystemPromptPrefix
            },
            set: { newValue in
                preferences.rewriteSystemPromptPrefix = newValue
            }
        )
    }

    @ViewBuilder
    func trackedSection<Content: View>(
        _ section: SettingsSection,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: SectionOffsetPreferenceKey.self,
                        value: [section: geometry.frame(in: .named("settingsScroll")).minY]
                    )
                }
            )
            .id(section)
    }

    func updateActiveSection(using offsets: [SettingsSection: CGFloat]) {
        guard !isProgrammaticScroll else { return }
        pendingSectionOffsets = offsets
        guard sectionTrackingThrottleTask == nil else { return }
        sectionTrackingThrottleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
            guard !Task.isCancelled else { return }
            if let offsets = pendingSectionOffsets {
                if let nearest = offsets.min(by: { abs($0.value - 12) < abs($1.value - 12) })?.key {
                    activeSection = nearest
                }
                pendingSectionOffsets = nil
            }
            sectionTrackingThrottleTask = nil
        }
    }

    var isAnyTranscriptionTransferInFlight: Bool {
        transcriptionModelLoadState.phase.isTransferInFlight || transcriptionModelLoadState.deletingModel != nil
    }

    var isGeneralSectionCustomized: Bool {
        !preferences.micDeviceUIDs.isEmpty
            || !preferences.alwaysAutoPaste
            || !preferences.restorePreviousClipboardAfterAutoPaste
            || preferences.muteSoundEffects
            || !preferences.duckSystemAudioWhileRecording
            || !preferences.collectScreenshotsWhileRecording
            || preferences.recordingPillPosition != .default
    }

    var isKeyboardShortcutsCustomized: Bool {
        _ = keyboardShortcutChangeNonce

        let managedTapShortcuts: [KeyboardShortcuts.Name] = [
            .activate,
            .activateAlt,
            .activateTertiary,
            .stopSession,
            .stopSessionAlt,
            .stopSessionTertiary,
            .captureScreenshot,
            .restartSession,
        ]
        let hasCustomizedTapShortcut = managedTapShortcuts.contains {
            KeyboardShortcuts.getShortcut(for: $0) != $0.defaultShortcut
        }
        let hasCustomizedHoldShortcut =
            preferences.holdShortcutKeyCode != ShellPreferences.defaultHoldShortcutKeyCode
            || preferences.holdShortcutModifiers != ShellPreferences.defaultHoldShortcutModifiers
            || preferences.holdShortcutKeyCodeAlt != ShellPreferences.defaultHoldShortcutKeyCodeAlt
            || preferences.holdShortcutModifiersAlt != ShellPreferences.defaultHoldShortcutModifiersAlt
            || preferences.holdShortcutKeyCodeTertiary != ShellPreferences.defaultHoldShortcutKeyCodeTertiary
            || preferences.holdShortcutModifiersTertiary != ShellPreferences.defaultHoldShortcutModifiersTertiary
        let hasCustomizedMouseShortcut =
            !preferences.startMouseButtonBindings.isEmpty
            || !preferences.stopMouseButtonBindings.isEmpty
            || !preferences.holdMouseButtonBindings.isEmpty

        return hasCustomizedTapShortcut || hasCustomizedHoldShortcut || hasCustomizedMouseShortcut
    }

    var hasWordReplacements: Bool {
        preferences.activeDictionaryData.replacements.contains { $0.sourcePackIDs.isEmpty }
    }

    var alwaysAutoPasteBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.alwaysAutoPaste
            },
            set: { newValue in
                preferences.alwaysAutoPaste = newValue
            }
        )
    }

    var restorePreviousClipboardBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.restorePreviousClipboardAfterAutoPaste
            },
            set: { newValue in
                preferences.restorePreviousClipboardAfterAutoPaste = newValue
            }
        )
    }

    var playSoundEffectsBinding: Binding<Bool> {
        Binding(
            get: {
                !preferences.muteSoundEffects
            },
            set: { newValue in
                preferences.muteSoundEffects = !newValue
            }
        )
    }

    var duckSystemAudioBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.duckSystemAudioWhileRecording
            },
            set: { newValue in
                preferences.duckSystemAudioWhileRecording = newValue
            }
        )
    }

    var pasteCopiedAttachmentsBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.collectScreenshotsWhileRecording
            },
            set: { newValue in
                preferences.collectScreenshotsWhileRecording = newValue
            }
        )
    }

    var saveScreenshotsToHistoryBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.saveScreenshotsToHistory
            },
            set: { newValue in
                preferences.saveScreenshotsToHistory = newValue
            }
        )
    }

    var assistantNoteModeBinding: Binding<AssistantNoteMode> {
        Binding(
            get: {
                preferences.assistantNoteMode
            },
            set: { newValue in
                preferences.assistantNoteMode = newValue
            }
        )
    }

    var noteSavingEnabledBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.noteSavingEnabled
            },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.18)) {
                    preferences.noteSavingEnabled = newValue
                }
            }
        )
    }

    var historyEnabledBinding: Binding<Bool> {
        Binding(
            get: {
                preferences.historyEnabled
            },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.18)) {
                    preferences.historyEnabled = newValue
                }
            }
        )
    }

    var recordingPillPositionBinding: Binding<RecordingPillPosition> {
        Binding(
            get: {
                preferences.recordingPillPosition
            },
            set: { newValue in
                preferences.recordingPillPosition = newValue
            }
        )
    }

    var microphonePermissionItem: PermissionChecklistItem? {
        readinessStore.snapshot.permissions.first(where: { $0.kind == .microphone })
    }

    var accessibilityPermissionItem: PermissionChecklistItem? {
        readinessStore.snapshot.permissions.first(where: { $0.kind == .postEvent })
    }

    var isMicrophoneAuthorized: Bool {
        microphonePermissionItem?.isAuthorized ?? false
    }

    var isAccessibilityAuthorized: Bool {
        accessibilityPermissionItem?.isAuthorized ?? false
    }

    var arePermissionsGranted: Bool {
        OnboardingPermissionGate.arePermissionsGranted(
            microphoneAuthorized: isMicrophoneAuthorized,
            accessibilityAuthorized: isAccessibilityAuthorized
        )
    }

    var speechEngineStatus: TranscriptionModelLoadState.ModelStatus {
        transcriptionModelLoadState.status(for: preferences.transcriptionModel)
    }

    var isSpeechEngineReady: Bool {
        let status = speechEngineStatus
        return status.isDownloaded && !status.isDownloading && !status.isPrewarming && !status.isLoading && !status.isDeleting
    }

    /// Setup only waits on the speech model. The assistant is a CLI the user already
    /// has, so it never blocks finishing setup.
    var areOnboardingModelsReady: Bool {
        isSpeechEngineReady
    }

    var onboardingStepSequence: [OnboardingStep] {
        OnboardingStep.allCases
    }

    var onboardingStepIndex: Int {
        (onboardingStepSequence.firstIndex(of: onboardingStep) ?? 0) + 1
    }

    func requestPermission(_ kind: PermissionKind) {
        readinessStore.requestPermission(for: kind)
    }

    func openPermissionRecovery(_ kind: PermissionKind) {
        readinessStore.openRecovery(for: kind)
    }

    init(
        preferences: ShellPreferences,
        readinessStore: ReadinessStore,
        mode: SetupWindowMode,
        historyCaptureService: any HistoryCapturing = HistoryCaptureService(),
        updatePillPositionPreview: @escaping (RecordingPillPosition?) -> Void,
        dismissWindow: @escaping () -> Void,
        openGuide: @escaping () -> Void,
        completeOnboarding: @escaping () -> Void
    ) {
        self.preferences = preferences
        self.readinessStore = readinessStore
        self.mode = mode
        self.updatePillPositionPreview = updatePillPositionPreview
        self.dismissWindow = dismissWindow
        self.openGuide = openGuide
        self.completeOnboarding = completeOnboarding
        _assistantSettingsViewModel = StateObject(
            wrappedValue: AIAssistantSettingsViewModel(preferences: preferences)
        )
        _assistantCLIViewModel = StateObject(
            wrappedValue: AssistantCLISettingsViewModel(preferences: preferences)
        )
        _historyVM = StateObject(
            wrappedValue: HistorySettingsViewModel(
                historyCaptureService: historyCaptureService,
                configuration: { preferences.historyConfiguration }
            )
        )
    }

    func chooseAssistantNoteFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Note Folder"
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(
            fileURLWithPath: preferences.assistantNoteConfiguration.resolvedFolderPath,
            isDirectory: true
        )

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        preferences.assistantNoteFolderPath = url.path
    }

    func chooseAssistantNoteAppendFile() {
        let panel = NSSavePanel()
        panel.title = "Choose Append File"
        panel.prompt = "Choose File"
        panel.canCreateDirectories = true
        panel.allowedFileTypes = ["md", "markdown", "txt"]
        if !preferences.assistantNoteAppendFilePath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: preferences.assistantNoteAppendFilePath)
                .deletingLastPathComponent()
            panel.nameFieldStringValue = URL(fileURLWithPath: preferences.assistantNoteAppendFilePath)
                .lastPathComponent
        } else {
            panel.nameFieldStringValue = "notes.md"
        }

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        preferences.assistantNoteAppendFilePath = url.path
    }

    func loadAssistantSystemPromptFromFile() {
        let panel = NSOpenPanel()
        panel.title = "Load Assistant System Prompt"
        panel.prompt = "Load Prompt"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .plainText,
            .utf8PlainText,
            UTType(filenameExtension: "md") ?? .plainText,
            UTType(filenameExtension: "markdown") ?? .plainText
        ]

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        guard let data = try? Data(contentsOf: url) else {
            return
        }

        preferences.rewriteSystemPromptPrefix = String(decoding: data, as: UTF8.self)
    }

    func chooseHistoryFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose History Folder"
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(
            fileURLWithPath: preferences.historyConfiguration.resolvedFolderPath,
            isDirectory: true
        )

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }

        preferences.historyFolderPath = url.path
        historyVM.reloadEntries()
    }

    func revealHistoryFolder() {
        let url = URL(fileURLWithPath: preferences.historyConfiguration.resolvedFolderPath, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealHistoryEntry(_ fileURL: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    func restoreDefaultGeneralSettings() {
        updatePillPositionPreview(nil)
        preferences.restoreDefaultGeneralSettings()
    }

    func restoreDefaultKeyboardShortcuts() {
        KeyboardShortcuts.reset(
            .activate,
            .activateAlt,
            .activateTertiary,
            .stopSession,
            .stopSessionAlt,
            .stopSessionTertiary,
            .captureScreenshot,
            .restartSession
        )
        preferences.restoreDefaultHoldShortcuts()
        HotkeyService.shared.configureHoldTarget()
        HotkeyService.shared.configureMouseBindings()
        HotkeyService.shared.refreshScreenshotShortcut()
        HotkeyService.shared.refreshRestartShortcut()
        keyboardShortcutChangeNonce &+= 1
    }

    func clearAllWordReplacements() {
        preferences.clearWordReplacements()
    }

    func onTapShortcutChanged() {
        keyboardShortcutChangeNonce &+= 1
    }

    func configureSetupWindowSize() {
        guard let window = NSApp.windows.first(where: {
            $0.identifier == NSUserInterfaceItemIdentifier("MouthKeyboardSetupWindow")
        }) else {
            return
        }

        window.setContentSize(
            NSSize(
                width: SetupWindowMetrics.width,
                height: SetupWindowMetrics.collapsedHeight
            )
        )
    }

    func scrollToSection(_ section: SettingsSection, proxy: ScrollViewProxy) {
        activeSection = section
        isProgrammaticScroll = true
        withAnimation(.easeInOut(duration: 0.22)) {
            proxy.scrollTo(section, anchor: .top)
        }

        scheduledFlashTask?.cancel()
        scheduledFlashTask = Task { @MainActor in
            // Slightly delay so the highlight happens after the scroll settles (or immediately if no scroll is needed).
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled else { return }
            flashedSection = section
            flashNonce &+= 1

            // Allow scroll-based section tracking to resume after the flash starts.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            isProgrammaticScroll = false
        }
    }

    func flashTrigger(for section: SettingsSection) -> Int {
        flashedSection == section ? flashNonce : 0
    }

    var body: some View {
        Group {
            if mode == .onboarding {
                onboardingBody
            } else {
                settingsBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(
            minWidth: SetupWindowMetrics.width,
            maxWidth: SetupWindowMetrics.width,
            minHeight: SetupWindowMetrics.collapsedHeight
        )
        .background(SetupColorPalette.appBackground)
        .preferredColorScheme(.dark)
        .onAppear {
            audioDeviceService.refresh()
            readinessStore.refresh()
            transcriptionModelLoadState.refreshStatus()
            configureSetupWindowSize()
            synchronizeOnboardingStepIfNeeded()
            persistOnboardingProgress()
            historyVM.reloadEntries()
            if mode == .onboarding && !preferences.launchAtLogin {
                preferences.setLaunchAtLogin(true)
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear {
            updatePillPositionPreview(nil)
            assistantSettingsViewModel.handleSettingsDismissed()
            cancelTryoutAdvance()
            permissionsAdvanceTask?.cancel()
            permissionsAdvanceTask = nil
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .default).autoconnect()) { _ in
            readinessStore.refresh()
            transcriptionModelLoadState.refreshStatus()
            if mode != .onboarding {
                historyVM.reloadEntries()
            }
        }
        .onChange(of: preferences.transcriptionModel) { _ in
            transcriptionModelLoadState.refreshStatus()
        }
        .onChange(of: preferences.historyFolderPath) { _, _ in
            historyVM.reloadEntries()
        }
        .onChange(of: onboardingStep) { _, newStep in
            persistOnboardingProgress()
            if newStep != .permissions {
                accessibilityWaitingForGrant = false
                permissionsAdvanceTask?.cancel()
                permissionsAdvanceTask = nil
            }
        }
        .onChange(of: arePermissionsGranted) { _, newValue in
            handlePermissionsGrantedChange(newValue)
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .default).autoconnect()) { _ in
            // Poll quickly while the Permissions step is open (status checks only,
            // never prompts) so it reacts almost instantly when the user flips
            // the Accessibility switch in System Settings.
            if mode == .onboarding, onboardingStep == .permissions, !arePermissionsGranted {
                readinessStore.refresh()
            }
        }
    }
}
