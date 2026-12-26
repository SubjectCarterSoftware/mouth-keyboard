import AppKit
import Combine
import KeyboardShortcuts
import SwiftUI
import UniformTypeIdentifiers

enum OnboardingBadgeTone {
    case neutral
    case success
    case warning
    case danger

    var foregroundStyle: Color {
        switch self {
        case .neutral:
            return .secondary
        case .success:
            return .green
        case .warning:
            return .orange
        case .danger:
            return .red
        }
    }

    var backgroundStyle: Color {
        switch self {
        case .neutral:
            return Color.white.opacity(0.08)
        case .success:
            return Color.green.opacity(0.15)
        case .warning:
            return Color.orange.opacity(0.16)
        case .danger:
            return Color.red.opacity(0.16)
        }
    }
}

struct OnboardingStatusBadge: View {
    let title: String
    let tone: OnboardingBadgeTone
    var systemImage: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tone.foregroundStyle)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tone.backgroundStyle, in: Capsule())
    }
}

/// Spacing shared by every onboarding step so the three steps read as one flow.
enum OnboardingRowMetrics {
    static let rowSpacing: CGFloat = 12
    static let rowPadding: CGFloat = 16
    static let contentSpacing: CGFloat = 12
    static let iconWidth: CGFloat = 28
    static let headerSpacing: CGFloat = 14
    static let minHeaderHeight: CGFloat = 40
    /// Single-line rows (Shortcuts step): every row is exactly this tall.
    static let compactRowHeight: CGFloat = 64
    /// Fixed leading column (icon + title + caption) in compact rows, so the
    /// controls on the right start at the same x in every row.
    static let compactLeadingWidth: CGFloat = 250

    /// Aligns secondary content (pickers, pills) under the row title.
    static var belowLeadingInset: CGFloat {
        iconWidth + headerSpacing
    }
}

/// The one row every onboarding step is built from: leading symbol, bold title,
/// at most one caption line, a trailing control or status, and optional
/// secondary content underneath.
struct OnboardingFeatureCard<Trailing: View, Below: View>: View {
    let systemImage: String
    let title: String
    var caption: String? = nil
    var isDimmed = false
    /// When set, the row is a single fixed-height line: fixed-width leading
    /// column, trailing controls left-aligned right after it.
    var compactHeight: CGFloat? = nil
    /// Indent `below` content under the title (off for half-width cards).
    var insetsBelow = true
    /// Stretch to the proposed height (equal-height card pairs).
    var fillsHeight = false
    let trailing: Trailing
    let below: Below

    init(
        systemImage: String,
        title: String,
        caption: String? = nil,
        isDimmed: Bool = false,
        compactHeight: CGFloat? = nil,
        insetsBelow: Bool = true,
        fillsHeight: Bool = false,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder below: () -> Below
    ) {
        self.systemImage = systemImage
        self.title = title
        self.caption = caption
        self.isDimmed = isDimmed
        self.compactHeight = compactHeight
        self.insetsBelow = insetsBelow
        self.fillsHeight = fillsHeight
        self.trailing = trailing()
        self.below = below()
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .lineLimit(compactHeight == nil ? nil : 1)

            if let caption {
                Text(caption)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(compactHeight == nil ? nil : 1)
                    .fixedSize(horizontal: false, vertical: compactHeight == nil)
            }
        }
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .frame(width: OnboardingRowMetrics.iconWidth)
    }

    @ViewBuilder
    private var header: some View {
        if compactHeight != nil {
            HStack(alignment: .center, spacing: 0) {
                HStack(alignment: .center, spacing: OnboardingRowMetrics.headerSpacing) {
                    icon
                    titleBlock
                    Spacer(minLength: 0)
                }
                .frame(width: OnboardingRowMetrics.compactLeadingWidth, alignment: .leading)

                trailing

                Spacer(minLength: 0)
            }
        } else {
            HStack(alignment: .center, spacing: OnboardingRowMetrics.headerSpacing) {
                icon
                titleBlock
                Spacer(minLength: 16)
                trailing
            }
            .frame(minHeight: OnboardingRowMetrics.minHeaderHeight)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OnboardingRowMetrics.contentSpacing) {
            header

            below
                .padding(.leading, insetsBelow ? OnboardingRowMetrics.belowLeadingInset : 0)
        }
        .padding(.horizontal, OnboardingRowMetrics.rowPadding)
        .padding(.vertical, compactHeight == nil ? OnboardingRowMetrics.rowPadding : 0)
        .frame(height: compactHeight)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: SettingsLayoutMetrics.cardCornerRadius, style: .continuous)
                .fill(Color(white: 0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: SettingsLayoutMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
        )
        .opacity(isDimmed ? 0.5 : 1)
    }
}

extension OnboardingFeatureCard where Below == EmptyView {
    init(
        systemImage: String,
        title: String,
        caption: String? = nil,
        isDimmed: Bool = false,
        compactHeight: CGFloat? = nil,
        insetsBelow: Bool = true,
        fillsHeight: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(
            systemImage: systemImage,
            title: title,
            caption: caption,
            isDimmed: isDimmed,
            compactHeight: compactHeight,
            insetsBelow: insetsBelow,
            fillsHeight: fillsHeight,
            trailing: trailing,
            below: { EmptyView() }
        )
    }
}

/// Pure rules for the Permissions step, kept separate from the view so the
/// microphone-before-accessibility ordering is unit-testable.
enum OnboardingPermissionGate {
    enum MicrophoneAction: Equatable {
        case request
        case openSettings
        case none
    }

    /// Accessibility may only be requested once the microphone is granted.
    static func isAccessibilityActionEnabled(microphoneAuthorized: Bool) -> Bool {
        microphoneAuthorized
    }

    static func arePermissionsGranted(microphoneAuthorized: Bool, accessibilityAuthorized: Bool) -> Bool {
        microphoneAuthorized && accessibilityAuthorized
    }

    static func microphoneAction(for status: PermissionGrantState) -> MicrophoneAction {
        switch status {
        case .authorized:
            return .none
        case .notDetermined:
            return .request
        case .denied:
            return .openSettings
        }
    }
}

/// Small stand-in for the screen used on the Preferences step.
struct OnboardingPillPreview: View {
    let position: RecordingPillPosition

    private var alignment: Alignment {
        switch position {
        case .topLeft:
            return .topLeading
        case .topCenter:
            return .top
        case .topRight:
            return .topTrailing
        case .centerLeft:
            return .leading
        case .centerRight:
            return .trailing
        case .bottomLeft:
            return .bottomLeading
        case .bottomCenter:
            return .bottom
        case .bottomRight:
            return .bottomTrailing
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.06), Color.white.opacity(0.02)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
            )
            .frame(width: 200, height: 120)
            .overlay(alignment: alignment) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                    Text("Listening…")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.78), in: Capsule())
                .padding(8)
            }
    }
}

struct OnboardingProgressDots: View {
    let steps: [OnboardingStep]
    let currentStep: OnboardingStep

    var body: some View {
        HStack(spacing: 8) {
            ForEach(steps) { step in
                Circle()
                    .fill(step == currentStep ? Color.accentColor : Color.white.opacity(0.18))
                    .frame(width: 9, height: 9)
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(step == currentStep ? 0.35 : 0.08), lineWidth: 1)
                    )
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.05), in: Capsule())
    }
}
