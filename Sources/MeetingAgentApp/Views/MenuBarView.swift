import AppKit
import MeetingAgentCore
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(
                    systemName: viewModel.isRecording
                        ? (viewModel.isRecordingPaused ? "pause.circle.fill" : "record.circle.fill")
                        : "waveform.circle.fill"
                )
                .foregroundStyle(
                    viewModel.isRecording
                        ? (viewModel.isRecordingPaused ? .orange : .red)
                        : .accentColor
                )
                Text("axis-meeting")
                    .font(.headline)
                Text("纯离线")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Spacer()
                if viewModel.isRecording && viewModel.isRecordingPaused {
                    Text("已暂停")
                        .font(.caption2.bold())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
            }

            Text(viewModel.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if viewModel.isRecording {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(
                            "\(viewModel.isRecordingPaused ? "暂停于" : "已录制")：\(TranscriptSegment.formatTime(viewModel.recordingElapsed))"
                        )
                        .font(.title3.monospacedDigit().bold())
                        .foregroundStyle(viewModel.isRecordingPaused ? .orange : .red)

                        Spacer()
                    }

                    // 麦克风 / 系统音迷你音量条
                    HStack(spacing: 10) {
                        miniLevelBar(
                            label: "麦克风",
                            level: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                            color: .green
                        )
                        if viewModel.captureSystemAudio {
                            miniLevelBar(
                                label: "系统音",
                                level: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                                color: .blue
                            )
                        }
                    }

                    // 最新 2 条实时转录字幕卡片预览
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Image(systemName: "captions.bubble.fill")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                            Text("实时字幕预览")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("共 \(viewModel.liveSegments.count) 段")
                                .font(.caption2)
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
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }

            Divider()

            Button {
                viewModel.toggleRecording()
            } label: {
                Label(
                    viewModel.isRecording ? "停止录音并生成纪要" : "开始离线录音",
                    systemImage: viewModel.isRecording ? "stop.fill" : "mic.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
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
                .controlSize(.small)
            }

            Button {
                viewModel.toggleMiniWindowMode()
            } label: {
                Label(
                    viewModel.isMiniWindowMode ? "展开完整主窗口" : "切换悬浮迷你窗",
                    systemImage: viewModel.isMiniWindowMode ? "pip.exit" : "pip.enter"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                viewModel.exportMarkdownToDefaultDirectory()
            } label: {
                Label("一键导出当前会议为 .md", systemImage: "doc.text.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.selectedMeeting == nil)

            Divider()

            HStack {
                Button("打开主窗口") {
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        window.makeKeyAndOrderFront(nil)
                    }
                }
                Spacer()
                Button("退出") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 316)
    }

    private func miniLevelBar(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule()
                        .fill(color)
                        .frame(width: max(2, geo.size.width * CGFloat(min(1, max(0, level)))))
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }

    private func miniLiveSubtitleCard(_ seg: TranscriptSegment) -> some View {
        let isMic = seg.source == .microphone || seg.speakerID == "ME"
        let speakerColor: Color = isMic ? .blue : .purple
        let speakerLabel = isMic ? "我" : (seg.speakerID.isEmpty ? "对方" : seg.speakerID)

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(seg.formattedTimestamp)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(speakerLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(speakerColor)
                    .padding(.horizontal, 5)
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
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
