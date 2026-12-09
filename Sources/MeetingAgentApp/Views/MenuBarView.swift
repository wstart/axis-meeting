import AppKit
import MeetingAgentCore
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        let isAPIBased = viewModel.settings.llmBackend.isAPIBased

        VStack(alignment: .leading, spacing: 10) {
            // 1. Control Center 顶栏
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(AxisTheme.brandGradient)
                        .frame(width: 26, height: 26)
                        .shadow(color: Color.accentColor.opacity(0.24), radius: 4, x: 0, y: 1.5)
                    Image(systemName: "waveform")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .overlay(
                    Circle()
                        .strokeBorder(.white.opacity(0.24), lineWidth: 0.8)
                )

                Text("axis-meeting")
                    .font(.headline)

                Spacer(minLength: 4)

                AxisBadgePill(
                    text: isAPIBased ? "API + 离线语音" : "100% 纯离线",
                    icon: isAPIBased ? "bolt.horizontal.fill" : "lock.shield.fill",
                    color: isAPIBased ? .blue : .green,
                    prominent: true
                )
            }

            // 状态摘要条
            HStack(spacing: 6) {
                Circle()
                    .fill(
                        viewModel.isRecording
                            ? (viewModel.isRecordingPaused ? Color.orange : Color.red)
                            : Color.green
                    )
                    .frame(width: 6, height: 6)

                Text(viewModel.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Spacer(minLength: 4)

                if viewModel.isRecording && viewModel.isRecordingPaused {
                    AxisBadgePill(
                        text: "已暂停",
                        icon: "pause.fill",
                        color: .orange,
                        prominent: true
                    )
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
            )

            // 2. 录音控制中心状态卡片
            if viewModel.isRecording {
                recordingStatusCard
            }

            // 3. 主控录音操作区
            VStack(spacing: 8) {
                Button {
                    viewModel.toggleRecording()
                } label: {
                    Label(
                        viewModel.isRecording ? "停止录音并生成纪要" : "开始离线录音",
                        systemImage: viewModel.isRecording ? "stop.fill" : "mic.fill"
                    )
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(viewModel.isRecording ? .red : .accentColor)
                .disabled(viewModel.isBusy)

                if viewModel.isRecording {
                    HStack(spacing: 8) {
                        Button {
                            viewModel.togglePauseRecording()
                        } label: {
                            Label(
                                viewModel.isRecordingPaused ? "继续" : "暂停",
                                systemImage: viewModel.isRecordingPaused ? "play.fill" : "pause.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(viewModel.isRecordingPaused ? .orange : nil)

                        Button {
                            viewModel.addBookmarkAtCurrentTime()
                        } label: {
                            Label("⭐ 记重点打点", systemImage: "bookmark.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.regular)
                }
            }

            // 4. 快捷动作卡片
            VStack(spacing: 2) {
                MenuBarActionRow(
                    title: viewModel.isMiniWindowMode ? "展开完整主窗口" : "切换悬浮迷你窗",
                    icon: viewModel.isMiniWindowMode ? "pip.exit" : "pip.enter",
                    iconColor: .accentColor
                ) {
                    viewModel.toggleMiniWindowMode()
                }

                Divider()
                    .padding(.horizontal, 8)

                MenuBarActionRow(
                    title: "一键导出当前会议为 .md",
                    icon: "doc.text.fill",
                    iconColor: .blue,
                    isDisabled: viewModel.selectedMeeting == nil
                ) {
                    viewModel.exportMarkdownToDefaultDirectory()
                }
            }
            .padding(4)
            .axisSurfaceCard(
                cornerRadius: 11,
                fillOpacity: 0.92,
                borderColor: Color.primary.opacity(0.08),
                shadowOpacity: 0.035
            )

            // 5. 底部窗口与退出控制栏
            HStack(spacing: 8) {
                MenuBarFooterButton(title: "打开主窗口", icon: "macwindow") {
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        window.makeKeyAndOrderFront(nil)
                    }
                }

                MenuBarFooterButton(title: "退出", icon: "power", isDestructive: true) {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 332)
    }

    private var recordingStatusCard: some View {
        let isPaused = viewModel.isRecordingPaused
        let accentColor: Color = isPaused ? .orange : .red
        let glowGradient = isPaused
            ? LinearGradient(
                colors: [Color.orange.opacity(0.13), Color.yellow.opacity(0.04)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            : AxisTheme.recordingGradient

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6.5, height: 6.5)
                        Text(isPaused ? "暂停于" : "正在录制")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                    }

                    Text(TranscriptSegment.formatTime(viewModel.recordingElapsed))
                        .font(.system(size: 24, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(accentColor)
                }

                Spacer(minLength: 6)

                // 双轨频谱跳动条
                VStack(alignment: .trailing, spacing: 4) {
                    AxisAudioSpectrumMeter(
                        label: "麦克风",
                        level: isPaused ? 0 : viewModel.micLevel,
                        color: .green,
                        compact: true
                    )
                    if viewModel.captureSystemAudio {
                        AxisAudioSpectrumMeter(
                            label: "系统音",
                            level: isPaused ? 0 : viewModel.systemLevel,
                            color: .blue,
                            compact: true
                        )
                    }
                }
            }

            // 最新 2 条实时转录字幕卡片预览
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "captions.bubble.fill")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                    Text("实时字幕预览")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("共 \(viewModel.liveSegments.count) 段")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if viewModel.liveSegments.isEmpty {
                    Text("正在聆听，停顿约 1~2 秒后实时显示...")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(Array(viewModel.liveSegments.suffix(2))) { seg in
                        miniLiveSubtitleCard(seg)
                    }
                }
            }
            .padding(8)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.78),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                .fill(glowGradient)
        )
        .axisSurfaceCard(
            cornerRadius: AxisTheme.cardCornerRadius,
            fillOpacity: 0.72,
            borderColor: accentColor.opacity(0.28),
            borderWidth: 1,
            shadowOpacity: 0.06
        )
    }

    private func miniLiveSubtitleCard(_ seg: TranscriptSegment) -> some View {
        let isMic = seg.source == .microphone || seg.speakerID == "ME"
        let speakerColor = AxisTheme.speakerColor(speakerID: seg.speakerID, source: seg.source)
        let speakerLabel = isMic ? "我" : (seg.speakerID.isEmpty ? "对方" : seg.speakerID)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(seg.formattedTimestamp)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(speakerLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(speakerColor)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1)
                    .background(speakerColor.opacity(0.14), in: Capsule())
                if seg.isStarred {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                }
            }
            Text(seg.text)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.75),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }
}

private struct MenuBarActionRow: View {
    let title: String
    let icon: String
    let iconColor: Color
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill((isDisabled ? Color.secondary : iconColor).opacity(0.14))
                        .frame(width: 24, height: 24)
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isDisabled ? .secondary : iconColor)
                }

                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isDisabled ? .secondary : .primary)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(isHovered && !isDisabled ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1.0)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

private struct MenuBarFooterButton: View {
    let title: String
    let icon: String
    var isDestructive: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.callout.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isHovered
                            ? (isDestructive ? Color.red.opacity(0.10) : Color.primary.opacity(0.06))
                            : Color.primary.opacity(0.03)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovered && isDestructive
                            ? Color.red.opacity(0.25)
                            : Color.primary.opacity(0.07),
                        lineWidth: 0.8
                    )
            )
            .foregroundStyle(isHovered && isDestructive ? .red : .secondary)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
