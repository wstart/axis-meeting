import AppKit
import MeetingAgentCore
import SwiftUI

// MARK: - axis-meeting Unified Native macOS Design System

enum AxisTheme {
    static let cardCornerRadius: CGFloat = 12
    static let innerCornerRadius: CGFloat = 8

    static let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.22, green: 0.47, blue: 0.98),
            Color(red: 0.38, green: 0.33, blue: 0.95)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let subtleHeroGradient = LinearGradient(
        colors: [
            Color.accentColor.opacity(0.11),
            Color.purple.opacity(0.05),
            Color.clear
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let recordingGradient = LinearGradient(
        colors: [
            Color.red.opacity(0.10),
            Color.orange.opacity(0.04)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// 为不同说话人分配稳定、高辨识度且明暗模式兼顾的语义色彩
    static func speakerColor(speakerID: String, source: AudioTrackSource) -> Color {
        if source == .microphone || speakerID == "ME" {
            return Color(red: 0.16, green: 0.48, blue: 0.96) // Royal Blue
        }
        let palette: [Color] = [
            Color(red: 0.55, green: 0.33, blue: 0.92), // Violet
            Color(red: 0.08, green: 0.62, blue: 0.58), // Teal
            Color(red: 0.88, green: 0.44, blue: 0.16), // Warm Amber
            Color(red: 0.82, green: 0.26, blue: 0.52), // Rose
            Color(red: 0.25, green: 0.60, blue: 0.32)  // Emerald
        ]
        if speakerID.hasPrefix("Speaker "),
           let num = Int(speakerID.replacingOccurrences(of: "Speaker ", with: "")),
           num >= 1 {
            return palette[(num - 1) % palette.count]
        }
        let hash = abs(speakerID.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) })
        return palette[hash % palette.count]
    }

    static func speakerInitial(displayName: String, speakerID: String, source: AudioTrackSource) -> String {
        if source == .microphone || speakerID == "ME" {
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed != "ME" {
                return String(trimmed.prefix(1)).uppercased()
            }
            return "我"
        }
        let cleaned = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("Speaker "),
           let num = Int(cleaned.replacingOccurrences(of: "Speaker ", with: "")) {
            return "S\(num)"
        }
        if let first = cleaned.first {
            return String(first).uppercased()
        }
        return "对"
    }
}

// MARK: - Surface Card Modifier

struct AxisCardModifier: ViewModifier {
    var cornerRadius: CGFloat = AxisTheme.cardCornerRadius
    var fillOpacity: Double = 1.0
    var borderColor: Color = Color.primary.opacity(0.08)
    var borderWidth: CGFloat = 1
    var shadowOpacity: Double = 0.04

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(fillOpacity))
                    .shadow(color: .black.opacity(shadowOpacity), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            )
    }
}

extension View {
    func axisSurfaceCard(
        cornerRadius: CGFloat = AxisTheme.cardCornerRadius,
        fillOpacity: Double = 1.0,
        borderColor: Color = Color.primary.opacity(0.08),
        borderWidth: CGFloat = 1,
        shadowOpacity: Double = 0.04
    ) -> some View {
        modifier(
            AxisCardModifier(
                cornerRadius: cornerRadius,
                fillOpacity: fillOpacity,
                borderColor: borderColor,
                borderWidth: borderWidth,
                shadowOpacity: shadowOpacity
            )
        )
    }
}

// MARK: - Reusable Section Card (Replaces Dated AppKit GroupBox)

struct AxisSectionCard<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let icon: String
    var accent: Color = .accentColor
    var countBadge: Int? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    init(
        title: String,
        subtitle: String? = nil,
        icon: String,
        accent: Color = .accentColor,
        countBadge: Int? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.accent = accent
        self.countBadge = countBadge
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .frame(width: 26, height: 26)
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        if let countBadge {
                            Text("\(countBadge)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(accent.opacity(0.14), in: Capsule())
                                .foregroundStyle(accent)
                        }
                    }

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 6)

                trailing()
            }

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .axisSurfaceCard()
    }
}

extension AxisSectionCard where Trailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        icon: String,
        accent: Color = .accentColor,
        countBadge: Int? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            icon: icon,
            accent: accent,
            countBadge: countBadge,
            trailing: { EmptyView() },
            content: content
        )
    }
}

// MARK: - Speaker Initials Avatar Badge

struct AxisSpeakerAvatar: View {
    let displayName: String
    let speakerID: String
    let source: AudioTrackSource
    var size: CGFloat = 22

    var body: some View {
        let color = AxisTheme.speakerColor(speakerID: speakerID, source: source)
        let initial = AxisTheme.speakerInitial(displayName: displayName, speakerID: speakerID, source: source)

        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.24), color.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .overlay(
                    Circle()
                        .strokeBorder(color.opacity(0.35), lineWidth: 0.8)
                )

            Text(initial)
                .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                .foregroundStyle(color)
        }
    }
}

// MARK: - Metadata / Status Pill

struct AxisBadgePill: View {
    let text: String
    var icon: String? = nil
    var color: Color = .secondary
    var prominent: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: prominent ? .semibold : .medium))
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(
            color.opacity(prominent ? 0.16 : 0.09),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(color.opacity(prominent ? 0.30 : 0.14), lineWidth: 0.75)
        )
        .foregroundStyle(prominent ? color : .secondary)
    }
}

// MARK: - Multi-Bar Segmented Audio Spectrum Meter

struct AxisAudioSpectrumMeter: View {
    let label: String
    let level: Float
    let color: Color
    var barCount: Int = 6
    var compact: Bool = false

    var body: some View {
        let clamped = CGFloat(min(1.0, max(0.0, level)))
        // 轻微非线性增益让普通说话音量也有灵动跳动感
        let boosted = pow(clamped, 0.62)

        HStack(spacing: compact ? 3.5 : 5) {
            Text(label)
                .font(.system(size: compact ? 10 : 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<barCount, id: \.self) { idx in
                    let threshold = CGFloat(idx + 1) / CGFloat(barCount)
                    let isLit = boosted >= (threshold * 0.82)
                    let height: CGFloat = compact ? (5 + CGFloat(idx % 3) * 2) : (6 + CGFloat(idx % 3) * 2.5)

                    Capsule()
                        .fill(isLit ? color : Color.secondary.opacity(0.18))
                        .frame(width: compact ? 2.5 : 3, height: height)
                }
            }
            .animation(.easeOut(duration: 0.12), value: boosted)
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2.5 : 3.5)
        .background(Color.primary.opacity(0.035), in: Capsule())
    }
}
