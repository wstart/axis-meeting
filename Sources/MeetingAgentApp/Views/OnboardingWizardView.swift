import AppKit
import MeetingAgentCore
import SwiftUI

struct OnboardingWizardView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @EnvironmentObject private var downloads: ModelDownloadStore

    var body: some View {
        VStack(spacing: 0) {
            welcomeHeader
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    audioPermissionCard
                    asrModelCard
                    llmEngineCard
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()
            footerBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            viewModel.refreshPermissionsStatus()
            viewModel.refreshFluidAudioStatus()
        }
    }

    // MARK: - Top Welcome Header

    private var welcomeHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AxisTheme.brandGradient)
                    .frame(width: 44, height: 44)
                    .shadow(color: Color.accentColor.opacity(0.24), radius: 7, x: 0, y: 2)
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("欢迎使用 axis-meeting")
                    .font(.title3.weight(.bold))
                Text("纯原生 macOS 实时会议转录与智能纪要 · 1 分钟完成环境自检")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            readinessPill
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            ZStack {
                Color(nsColor: .controlBackgroundColor).opacity(0.55)
                AxisTheme.subtleHeroGradient
            }
        )
    }

    private var readinessPill: some View {
        let step1Done = viewModel.micPermissionGranted
        let step2Done = downloads.fluidAudioStatus.senseVoiceReady || viewModel.settings.transcriptionBackend == .appleSpeech
        let step3Done = viewModel.apiConnectionStatus.contains("成功") || viewModel.apiConnectionStatus.contains("已发现")
        let stepStates = [step1Done, step2Done, step3Done]
        let readyCount = stepStates.filter { $0 }.count
        let allReady = readyCount == 3

        return HStack(spacing: 8) {
            HStack(spacing: 3.5) {
                ForEach(Array(stepStates.enumerated()), id: \.offset) { _, done in
                    Capsule()
                        .fill(done ? Color.green : Color.secondary.opacity(0.24))
                        .frame(width: done ? 13 : 8, height: 5)
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: stepStates)

            Text(allReady ? "3/3 已就绪" : "就绪度 \(readyCount)/3")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(allReady ? .green : .primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .axisSurfaceCard(
            cornerRadius: 999,
            borderColor: allReady ? Color.green.opacity(0.35) : Color.primary.opacity(0.10),
            shadowOpacity: 0.04
        )
    }

    // MARK: - Step 1: Audio Permissions

    private var audioPermissionCard: some View {
        wizardCard(
            step: 1,
            title: "音频采集权限",
            icon: "mic.fill",
            badgeText: viewModel.micPermissionGranted ? "麦克风已授权" : "待授权麦克风",
            badgeColor: viewModel.micPermissionGranted ? .green : .orange,
            isCompleted: viewModel.micPermissionGranted
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("系统音频说明（首次勾选含系统音频开录时由 macOS 弹窗授权，免装虚拟声卡）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        viewModel.requestMicPermissionFromWizard()
                    } label: {
                        Label(
                            viewModel.micPermissionGranted ? "麦克风已授权" : "授权麦克风",
                            systemImage: viewModel.micPermissionGranted ? "checkmark.circle.fill" : "mic.badge.plus"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(viewModel.micPermissionGranted ? .green : .accentColor)
                    .controlSize(.small)

                    Button {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Label("打开系统隐私设置", systemImage: "gearshape.arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button {
                        viewModel.refreshPermissionsStatus()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("刷新麦克风授权状态")
                }
            }
        }
    }

    // MARK: - Step 2: Offline Realtime ASR Model

    private var asrModelCard: some View {
        let isReady = downloads.fluidAudioStatus.senseVoiceReady
        let usingAppleFallback = viewModel.settings.transcriptionBackend == .appleSpeech

        return wizardCard(
            step: 2,
            title: "离线实时转录模型 (SenseVoice ANE)",
            icon: "waveform.badge.mic",
            badgeText: isReady ? "已就绪" : (usingAppleFallback ? "已切 Apple 语音" : "待下载"),
            badgeColor: isReady ? .green : (usingAppleFallback ? .blue : .orange),
            isCompleted: isReady || usingAppleFallback
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if isReady {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text("已就绪 · 支持低延迟实时转录")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    HStack(spacing: 8) {
                        Button {
                            viewModel.downloadFluidAudioModelsViaHFD()
                        } label: {
                            HStack(spacing: 6) {
                                if downloads.isDownloadingASR {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                }
                                Text(downloads.isDownloadingASR ? "正在高速下载..." : "一键高速下载 (hfd)")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(downloads.isDownloadingASR)

                        if downloads.isDownloadingASR {
                            Button("取消") {
                                downloads.cancelASRDownload()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        if !usingAppleFallback {
                            Button("改用 Apple 原生离线语音") {
                                viewModel.settings.transcriptionBackend = .appleSpeech
                                viewModel.saveSettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Spacer()
                    }

                    Text(
                        usingAppleFallback
                            ? "当前已切换为「Apple 原生离线语音」备选方案，无需下载即可直接开录；也可随时下载 SenseVoice ANE 获得更快中英混排识别。"
                            : "备选提示：若暂不下载模型，可在上方或设置中切换为「Apple 原生离线语音」直接转录。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    if !downloads.asrDownloadStatus.isEmpty {
                        Text(downloads.asrDownloadStatus)
                            .font(.caption2)
                            .foregroundStyle(downloads.asrDownloadStatus.hasPrefix("下载失败") ? .red : .secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
    }

    // MARK: - Step 3: LLM Summary Engine

    private var llmEngineCard: some View {
        let endpointDisplay = viewModel.settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelDisplay = viewModel.settings.apiModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isError = viewModel.apiConnectionStatus.contains("失败")
        let isSuccess = viewModel.apiConnectionStatus.contains("成功") || viewModel.apiConnectionStatus.contains("已发现")

        return wizardCard(
            step: 3,
            title: "大模型总结引擎 (\(endpointDisplay.isEmpty ? "未配置" : endpointDisplay))",
            icon: "sparkles",
            badgeText: isSuccess ? "连通正常" : (isError ? "连接异常" : "可测试"),
            badgeColor: isSuccess ? .green : (isError ? .red : .secondary),
            isCompleted: isSuccess
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(viewModel.settings.llmBackend.isAPIBased ? "当前接口：" : "当前后端：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(
                        viewModel.settings.llmBackend.isAPIBased
                            ? "\(endpointDisplay.isEmpty ? "未设置地址" : endpointDisplay) · \(modelDisplay.isEmpty ? "未设模型" : modelDisplay)"
                            : viewModel.settings.llmBackend.displayName
                    )
                    .font(.caption.monospaced())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }

                HStack(spacing: 8) {
                    Button {
                        viewModel.testAPIConnection()
                    } label: {
                        HStack(spacing: 6) {
                            if viewModel.isTestingAPIConnection {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                            }
                            Text(viewModel.isTestingAPIConnection ? "正在测试..." : "一键测试 API")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.isTestingAPIConnection)

                    if !viewModel.apiConnectionStatus.isEmpty {
                        HStack(spacing: 5) {
                            Image(
                                systemName: isError
                                    ? "xmark.octagon.fill"
                                    : (isSuccess ? "checkmark.circle.fill" : "info.circle")
                            )
                            .foregroundStyle(isError ? .red : (isSuccess ? .green : .secondary))
                            Text(viewModel.apiConnectionStatus)
                                .font(.caption)
                                .foregroundStyle(isError ? .red : (isSuccess ? .primary : .secondary))
                                .lineLimit(2)
                        }
                    }

                    Spacer()
                }
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("下次不再自动弹出（可在设置或工具栏随时重新打开）")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Button("开始使用 axis-meeting") {
                viewModel.completeOnboarding()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    // MARK: - Reusable Card Shell

    private func wizardCard<Content: View>(
        step: Int,
        title: String,
        icon: String,
        badgeText: String,
        badgeColor: Color,
        isCompleted: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    if isCompleted {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.green, Color(red: 0.14, green: 0.68, blue: 0.34)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .shadow(color: Color.green.opacity(0.28), radius: 3, x: 0, y: 1)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .fill(Color.accentColor.opacity(0.15))
                        Text("\(step)")
                            .font(.caption2.bold().monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(width: 22, height: 22)
                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isCompleted)

                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isCompleted ? .green : Color.accentColor)

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                AxisBadgePill(
                    text: badgeText,
                    color: badgeColor,
                    prominent: isCompleted || badgeColor != .secondary
                )
            }

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .axisSurfaceCard(
            cornerRadius: AxisTheme.cardCornerRadius,
            fillOpacity: 1.0,
            borderColor: isCompleted ? Color.green.opacity(0.28) : Color.primary.opacity(0.08),
            borderWidth: 1,
            shadowOpacity: isCompleted ? 0.055 : 0.04
        )
    }
}
