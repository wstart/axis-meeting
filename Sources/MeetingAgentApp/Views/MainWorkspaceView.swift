import Foundation
import MeetingAgentCore
import SwiftUI
import UniformTypeIdentifiers

private final class DroppedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func snapshot() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}

private enum CompactDetailPane: String, CaseIterable, Identifiable {
    case transcript = "逐字稿与回放"
    case inspector = "纪要 · MD · 问答"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .transcript: return "text.alignleft"
        case .inspector: return "sparkles.rectangle.stack"
        }
    }
}

struct MainWorkspaceView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @State private var showSidebar = true
    @State private var lastIsSingleColumn: Bool?
    @State private var showSettingsSheet = false
    @State private var isDropTargeted = false
    @State private var compactDetailPane: CompactDetailPane = .transcript
    @State private var showHistoryDuringRecording = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        GeometryReader { geo in
            Group {
                if viewModel.isMiniWindowMode {
                    MiniRecorderWorkspaceView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    fullWorkspace(size: geo.size)
                }
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsView(onClose: {
                    showSettingsSheet = false
                })
                .environmentObject(viewModel)
                .environmentObject(viewModel.playback)
                .environmentObject(viewModel.downloads)
                .frame(
                    width: min(740, max(560, geo.size.width - 40)),
                    height: min(610, max(460, geo.size.height - 40))
                )
            }
            .sheet(isPresented: $viewModel.showOnboardingSheet) {
                OnboardingWizardView()
                    .environmentObject(viewModel)
                    .environmentObject(viewModel.downloads)
                    .frame(
                        width: min(600, max(460, geo.size.width - 40)),
                        height: min(480, max(380, geo.size.height - 40))
                    )
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleFileDrop(providers: providers)
            }
            .overlay {
                if isDropTargeted {
                    dropTargetOverlay
                }
            }
            .overlay(alignment: .bottom) {
                bottomBanners
            }
            .onChange(of: viewModel.isRecording) { _, isRecording in
                if isRecording {
                    showHistoryDuringRecording = false
                }
            }
        }
    }

    // MARK: - Full Responsive Workspace

    private func fullWorkspace(size: CGSize) -> some View {
        let isCompactWidth = size.width < 980
        let isSingleColumn = size.width < 820

        return Group {
            if isSingleColumn {
                ZStack(alignment: .leading) {
                    detailContent(isCompactWidth: isCompactWidth)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                    if showSidebar {
                        Color.black.opacity(0.18)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showSidebar = false
                                }
                            }

                        HStack(spacing: 0) {
                            sidebar
                                .frame(width: 245)
                                .frame(maxHeight: .infinity, alignment: .top)
                            Divider()
                        }
                        .background(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.18), radius: 12, x: 4)
                        .transition(.move(edge: .leading))
                    }
                }
            } else {
                HSplitView {
                    if showSidebar {
                        sidebar
                            .frame(
                                minWidth: isCompactWidth ? 215 : 255,
                                idealWidth: isCompactWidth ? 235 : 295,
                                maxWidth: isCompactWidth ? 255 : 400,
                                maxHeight: .infinity,
                                alignment: .top
                            )
                            .layoutPriority(1)
                    }

                    detailContent(isCompactWidth: isCompactWidth)
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .onAppear {
            lastIsSingleColumn = isSingleColumn
            if isSingleColumn {
                showSidebar = false
            }
        }
        .onChange(of: isSingleColumn) { _, newValue in
            guard lastIsSingleColumn != newValue else { return }
            lastIsSingleColumn = newValue
            withAnimation(.easeInOut(duration: 0.18)) {
                showSidebar = !newValue
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showSidebar.toggle()
                    }
                } label: {
                    Label("切换侧边栏", systemImage: "sidebar.left")
                }
                .help(showSidebar ? "收起会议列表侧边栏" : "展开会议列表侧边栏")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                recordingControlButton

                Toggle(isOn: $viewModel.captureSystemAudio) {
                    Label("含系统音频", systemImage: "speaker.wave.2")
                }
                .toggleStyle(.checkbox)
                .disabled(viewModel.isRecording)
                .help("开启后通过 Core Audio Process Tap 同时捕获会议软件对方声音")

                Button {
                    viewModel.importAudioFile()
                } label: {
                    Label("导入音频", systemImage: "square.and.arrow.down")
                }
                .disabled(viewModel.isRecording || viewModel.isBusy)
                .help("导入本地音频文件进行离线转写 (⌘O)")

                Divider()

                Menu {
                    Button("一键归档导出 .md") {
                        viewModel.exportMarkdownToDefaultDirectory()
                    }
                    .disabled(viewModel.selectedMeeting == nil)

                    Button("用默认应用打开 .md") {
                        viewModel.openExportedMarkdownInDefaultApp()
                    }
                    .disabled(viewModel.selectedMeeting == nil)

                    Button("另存为 .md 文件...") {
                        viewModel.exportMarkdownWithSavePanel()
                    }
                    .disabled(viewModel.selectedMeeting == nil)

                    Button("复制 Markdown 内容") {
                        viewModel.copyMarkdownToClipboard()
                    }
                    .disabled(viewModel.selectedMeeting == nil)

                    if viewModel.selectedMeeting?.lastExportedMarkdownPath != nil {
                        Divider()
                        Button("在 Finder 中显示上次导出") {
                            viewModel.revealLastExportedMarkdownInFinder()
                        }
                    }

                    Divider()

                    Button("批量导出全部会议 .md") {
                        viewModel.exportAllMeetingsToDefaultDirectory()
                    }
                    .disabled(viewModel.meetings.isEmpty)
                } label: {
                    Label("导出 MD", systemImage: "doc.text.fill")
                }
                .disabled(viewModel.selectedMeeting == nil && viewModel.meetings.isEmpty)

                Button {
                    viewModel.toggleMiniWindowMode()
                } label: {
                    Label("迷你窗", systemImage: "pip.enter")
                }
                .help("极简悬浮录音窗 (⌘⇧M)")

                Button {
                    viewModel.showOnboardingSheet = true
                } label: {
                    Label("向导", systemImage: "wand.and.stars")
                }
                .help("打开 axis-meeting 1 分钟安装与权限向导")

                Button {
                    showSettingsSheet = true
                } label: {
                    Label("设置", systemImage: "gearshape")
                }
            }
        }
    }

    // MARK: - Drop Overlay & Handler

    private var dropTargetOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(.ultraThinMaterial)

            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    Color.accentColor,
                    style: StrokeStyle(lineWidth: 3, dash: [10, 6])
                )
                .padding(10)

            VStack(spacing: 12) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("松开鼠标即可离线导入并转写音频")
                    .font(.title3.bold())
                Text("支持 wav / m4a / mp3 / aac / caf / flac / aiff 等音频文件 · 全程 100% 本机离线处理")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
        .padding(8)
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !matching.isEmpty else { return false }

        let vm = viewModel
        let collector = DroppedURLCollector()
        let group = DispatchGroup()

        for provider in matching {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data {
                    if let url = URL(dataRepresentation: data, relativeTo: nil) {
                        collector.append(url)
                    } else if let raw = String(data: data, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                              let url = URL(string: raw) {
                        collector.append(url)
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            let urls = collector.snapshot()
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                vm.handleDroppedAudioURLs(urls)
            }
        }
        return true
    }

    // MARK: - Toolbar Recording Control

    private var recordingControlButton: some View {
        Button {
            viewModel.toggleRecording()
        } label: {
            if viewModel.isRecording {
                Label(
                    "停止 \(TranscriptSegment.formatTime(viewModel.recordingElapsed))",
                    systemImage: "stop.circle.fill"
                )
                .foregroundStyle(.red)
            } else {
                Label("开始录音", systemImage: "record.circle")
            }
        }
        .disabled(viewModel.isBusy)
        .help(viewModel.isRecording ? "停止录音并开始离线转写 (⌘R)" : "开始离线录音 (⌘R)")
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            // Lightweight brand header
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(AxisTheme.brandGradient)
                        .frame(width: 22, height: 22)
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
                .shadow(color: Color.accentColor.opacity(0.24), radius: 4, y: 1)

                Text("axis-meeting")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                AxisBadgePill(
                    text: "\(viewModel.meetings.count) 场",
                    color: .accentColor,
                    prominent: !viewModel.meetings.isEmpty
                )
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Search box with focus glow
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSearchFocused ? Color.accentColor : .secondary)
                TextField("搜索会议标题或内容...", text: $viewModel.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($isSearchFocused)
                if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(isSearchFocused ? 1.0 : 0.85),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSearchFocused ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: isSearchFocused ? 1.3 : 0.8
                    )
            )
            .shadow(
                color: isSearchFocused ? Color.accentColor.opacity(0.16) : .clear,
                radius: 5,
                y: 1
            )
            .animation(.easeOut(duration: 0.15), value: isSearchFocused)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            if viewModel.filteredMeetings.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(AxisTheme.brandGradient)
                            .opacity(0.14)
                            .frame(width: 72, height: 72)
                        Circle()
                            .fill(AxisTheme.brandGradient)
                            .frame(width: 52, height: 52)
                            .shadow(color: Color.accentColor.opacity(0.28), radius: 8, y: 3)
                        Image(systemName: "waveform.badge.mic")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(spacing: 5) {
                        Text(viewModel.searchQuery.isEmpty ? "暂无本地会议记录" : "未找到匹配的会议")
                            .font(.headline)
                        Text(
                            viewModel.searchQuery.isEmpty
                                ? "点击右上角「开始录音」、拖入本地音频或点击「导入音频」，所有处理 100% 离线完成。"
                                : "请尝试更换搜索关键词。"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .padding(.horizontal, 18)
                    }

                    if viewModel.searchQuery.isEmpty {
                        Button {
                            viewModel.createSampleMeeting()
                        } label: {
                            Label("加载示例会议", systemImage: "sparkles")
                                .font(.callout.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                        .padding(.top, 2)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $viewModel.selectedMeetingID) {
                    ForEach(viewModel.filteredMeetings) { meeting in
                        SidebarMeetingRow(
                            meeting: meeting,
                            isSelected: viewModel.selectedMeetingID == meeting.id
                        )
                        .tag(meeting.id)
                        .contextMenu {
                            Button("一键导出 Markdown") {
                                viewModel.exportMarkdownToDefaultDirectory(for: meeting)
                            }
                            Button("在默认应用（Obsidian）打开 .md") {
                                viewModel.openExportedMarkdownInDefaultApp(for: meeting)
                            }
                            Divider()
                            Button("在 Finder 显示原音频") {
                                viewModel.revealAudioFileInFinder(for: meeting)
                            }
                            .disabled(meeting.audioFilePath == nil)

                            Button("在 Finder 显示已导出 .md") {
                                viewModel.revealLastExportedMarkdownInFinder(for: meeting)
                            }
                            .disabled(meeting.lastExportedMarkdownPath == nil)

                            Divider()
                            Button("删除记录", role: .destructive) {
                                viewModel.deleteMeeting(meeting.id)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .contentMargins(.top, 4, for: .scrollContent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
            HStack(spacing: 8) {
                Button {
                    viewModel.createSampleMeeting()
                } label: {
                    Label("新建示例", systemImage: "plus.circle")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.exportAllMeetingsToDefaultDirectory()
                } label: {
                    Label("全部导出", systemImage: "square.and.arrow.up.on.square")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.meetings.isEmpty)
                .opacity(viewModel.meetings.isEmpty ? 0.45 : 1.0)
                .help("将所有本地会议记录批量导出为 Markdown (⌘⇧E)")

                Spacer(minLength: 4)
                Text("共 \(viewModel.meetings.count) 场")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Detail Workspace

    private func detailContent(isCompactWidth: Bool) -> some View {
        GeometryReader { detailGeo in
            let detailWidth = detailGeo.size.width
            let isNarrowDetail = detailWidth < 700

            VStack(spacing: 0) {
                if viewModel.isRecording && !showHistoryDuringRecording {
                    if viewModel.isBusy {
                        busyStatusBar
                        Divider()
                    }
                    RecordingLiveStageView(
                        isCompact: isNarrowDetail || isCompactWidth,
                        onSwitchToHistory: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showHistoryDuringRecording = true
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if viewModel.isRecording || viewModel.isBusy {
                        compactRecordingOrBusyBar(isNarrow: isNarrowDetail)
                        Divider()
                    }

                    if let record = viewModel.selectedMeeting {
                        if isNarrowDetail {
                            compactSingleColumnDetail(record: record)
                        } else {
                            HSplitView {
                                TranscriptPaneView(record: record)
                                    .frame(
                                        minWidth: 300,
                                        idealWidth: 380,
                                        maxWidth: .infinity,
                                        maxHeight: .infinity,
                                        alignment: .topLeading
                                    )
                                MinutesAgentPaneView(record: record)
                                    .frame(
                                        minWidth: 340,
                                        maxWidth: .infinity,
                                        maxHeight: .infinity,
                                        alignment: .topLeading
                                    )
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        }
                    } else {
                        StudioWelcomeHeroView(
                            isCompact: isNarrowDetail || isCompactWidth,
                            isBusy: viewModel.isBusy,
                            isRecording: viewModel.isRecording,
                            onStartRecording: { viewModel.toggleRecording() },
                            onImportAudio: { viewModel.importAudioFile() },
                            onCreateSample: { viewModel.createSampleMeeting() }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func compactSingleColumnDetail(record: MeetingRecord) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(CompactDetailPane.allCases) { pane in
                    let isSelected = compactDetailPane == pane
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            compactDetailPane = pane
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: pane.icon)
                                .font(.caption.weight(.semibold))
                            Text(pane.rawValue)
                                .font(.callout.weight(isSelected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(
                            isSelected
                                ? Color.accentColor.opacity(0.15)
                                : Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16),
                                    lineWidth: 1
                                )
                        )
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))

            Divider()

            Group {
                switch compactDetailPane {
                case .transcript:
                    TranscriptPaneView(record: record)
                case .inspector:
                    MinutesAgentPaneView(record: record)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Compact Status Bar (when viewing history during recording or busy)

    private func compactRecordingOrBusyBar(isNarrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.isRecording {
                HStack(spacing: 10) {
                    RecordingPulseIndicator(
                        isRecording: viewModel.isRecording,
                        isPaused: viewModel.isRecordingPaused,
                        elapsed: viewModel.recordingElapsed,
                        statusText: isNarrow ? nil : viewModel.statusMessage
                    )

                    HStack(spacing: 6) {
                        AxisAudioSpectrumMeter(
                            label: isNarrow ? "麦" : "麦克风",
                            level: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                            color: .green,
                            barCount: isNarrow ? 5 : 6,
                            compact: isNarrow
                        )
                        if viewModel.captureSystemAudio {
                            AxisAudioSpectrumMeter(
                                label: isNarrow ? "系" : "系统音",
                                level: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                                color: .blue,
                                barCount: isNarrow ? 5 : 6,
                                compact: isNarrow
                            )
                        }
                    }

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showHistoryDuringRecording = false
                        }
                    } label: {
                        Label("回到实时舞台", systemImage: "waveform.and.mic")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            if viewModel.isBusy {
                busyStatusBarContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var busyStatusBar: some View {
        busyStatusBarContent
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private var busyStatusBarContent: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(viewModel.statusMessage)
                .font(.callout)
                .lineLimit(1)
            if viewModel.progressValue > 0 {
                ProgressView(value: viewModel.progressValue)
                    .frame(width: 130)
            }
            Spacer()
            Button("取消") {
                viewModel.cancelActiveTask()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: - Bottom Toast & Error Banners

    private var bottomBanners: some View {
        VStack(spacing: 6) {
            if let error = viewModel.errorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(error)
                        .font(.callout)
                        .lineLimit(3)
                    Spacer()
                    Button("关闭") { viewModel.errorBanner = nil }
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 4)
                .padding(.horizontal, 20)
            }

            if let toast = viewModel.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.callout)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThickMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 4)
            }
        }
        .padding(.bottom, 16)
    }
}

// MARK: - Sidebar Meeting Row & Studio Welcome Hero

private struct SidebarMeetingRow: View {
    let meeting: MeetingRecord
    let isSelected: Bool

    private var hasBadges: Bool {
        meeting.minutes != nil || meeting.lastExportedMarkdownPath != nil || !meeting.bookmarks.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(meeting.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let summary = meeting.minutes?.oneLineSummary.trimmingCharacters(in: .whitespacesAndNewlines),
               !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary.opacity(0.9))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    timeAndDurationMeta
                    Spacer(minLength: 4)
                    if hasBadges {
                        badgePillsRow
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    timeAndDurationMeta
                    if hasBadges {
                        badgePillsRow
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.clear : Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.06), lineWidth: 0.75)
        )
        .padding(.vertical, 2)
        .help(meeting.title)
    }

    private var timeAndDurationMeta: some View {
        HStack(spacing: 4) {
            Text(meeting.createdAt.formatted(date: .numeric, time: .shortened))
                .lineLimit(1)
            Text("·")
            Text(TranscriptSegment.formatTime(meeting.duration))
                .lineLimit(1)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private var badgePillsRow: some View {
        HStack(spacing: 4) {
            if meeting.minutes != nil {
                sidebarPill(text: "✨ 纪要", color: .blue)
                    .help("已生成离线纪要")
            }
            if meeting.lastExportedMarkdownPath != nil {
                sidebarPill(text: "MD", color: .green)
                    .help("已导出 Markdown")
            }
            if !meeting.bookmarks.isEmpty {
                sidebarPill(text: "★ \(meeting.bookmarks.count)", color: .orange)
                    .help("包含 \(meeting.bookmarks.count) 个重点打点")
            }
        }
    }

    private func sidebarPill(text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                isSelected ? Color.white.opacity(0.22) : color.opacity(0.14),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.white.opacity(0.32) : color.opacity(0.24),
                        lineWidth: 0.6
                    )
            )
            .foregroundStyle(isSelected ? Color.primary : color)
    }
}

private struct StudioWelcomeHeroView: View {
    let isCompact: Bool
    let isBusy: Bool
    let isRecording: Bool
    let onStartRecording: () -> Void
    let onImportAudio: () -> Void
    let onCreateSample: () -> Void

    var body: some View {
        ZStack {
            AxisTheme.subtleHeroGradient
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 26) {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(AxisTheme.brandGradient)
                                .opacity(0.16)
                                .frame(width: 96, height: 96)
                                .blur(radius: 6)

                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(AxisTheme.brandGradient)
                                .frame(width: 68, height: 68)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                                )
                                .shadow(color: Color.accentColor.opacity(0.30), radius: 14, y: 6)

                            Image(systemName: "waveform.and.mic")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white)
                        }

                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Text("axis-meeting")
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)

                                AxisBadgePill(
                                    text: "100% 本机离线",
                                    icon: "lock.shield.fill",
                                    color: .accentColor,
                                    prominent: true
                                )
                            }

                            Text("原生 Swift 双轨录音、本地语音转写、大模型会议纪要与 Markdown 归档工作台。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 460)
                        }
                    }

                    if isCompact {
                        VStack(spacing: 10) {
                            quickCards
                        }
                        .frame(maxWidth: 680)
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            quickCards
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 680)
                    }
                }
                .padding(.horizontal, isCompact ? 18 : 32)
                .padding(.vertical, 36)
                .frame(maxWidth: .infinity, minHeight: 420)
            }
        }
    }

    @ViewBuilder
    private var quickCards: some View {
        StudioWelcomeActionCard(
            title: "开始双轨录音",
            subtitle: "捕获麦克风与系统音频，停顿即刻实时转写上屏",
            icon: "record.circle.fill",
            accent: .red,
            shortcutBadge: "⌘R",
            isDisabled: isBusy,
            action: onStartRecording
        )

        StudioWelcomeActionCard(
            title: "导入本地音频",
            subtitle: "选择 wav / m4a / mp3 等文件，或直接拖入窗口",
            icon: "square.and.arrow.down.fill",
            accent: .blue,
            shortcutBadge: "⌘O · 拖拽",
            isDisabled: isRecording || isBusy,
            action: onImportAudio
        )

        StudioWelcomeActionCard(
            title: "加载示例会议",
            subtitle: "一键生成示例逐字稿，体验智能纪要与 MD 导出",
            icon: "sparkles",
            accent: .purple,
            shortcutBadge: "一键体验",
            isDisabled: false,
            action: onCreateSample
        )
    }
}

private struct StudioWelcomeActionCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    let shortcutBadge: String
    let isDisabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(0.14))
                            .frame(width: 34, height: 34)
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    Spacer(minLength: 6)

                    Text(shortcutBadge)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.10), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(accent.opacity(0.22), lineWidth: 0.6)
                        )
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .axisSurfaceCard(
                cornerRadius: 13,
                fillOpacity: isHovered && !isDisabled ? 1.0 : 0.92,
                borderColor: isHovered && !isDisabled ? accent.opacity(0.45) : Color.primary.opacity(0.08),
                borderWidth: isHovered && !isDisabled ? 1.2 : 1,
                shadowOpacity: isHovered && !isDisabled ? 0.08 : 0.03
            )
            .scaleEffect(isHovered && !isDisabled ? 1.01 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1.0)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Immersive Recording Live Stage

private struct RecordingLiveStageView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let isCompact: Bool
    let onSwitchToHistory: () -> Void

    @State private var autoFollowLatest = true

    private var starredCount: Int {
        viewModel.liveSegments.filter(\.isStarred).count
    }

    var body: some View {
        VStack(spacing: 0) {
            topStatusCard
                .padding(.horizontal, isCompact ? 12 : 18)
                .padding(.top, 12)
                .padding(.bottom, 10)

            Divider()

            liveTranscriptFeed

            Divider()

            bottomQuickNoteBar
                .padding(.horizontal, isCompact ? 12 : 18)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var topStatusCard: some View {
        let stateColor: Color = viewModel.isRecordingPaused ? .orange : .red
        let cardGradient: LinearGradient = viewModel.isRecordingPaused
            ? LinearGradient(
                colors: [Color.orange.opacity(0.11), Color.yellow.opacity(0.03)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            : AxisTheme.recordingGradient

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    stageHeaderLeft
                    Spacer(minLength: 8)
                    stageHeaderActions
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        stageHeaderLeft
                        Spacer()
                        switchToHistoryButton
                    }
                    HStack(spacing: 8) {
                        pauseButton
                        bookmarkButton
                        Spacer()
                    }
                }
            }

            if viewModel.systemSilenceWarning && !viewModel.isRecordingPaused {
                Label("系统音暂未检测到信号，请确认系统音频采集权限或播放端音量", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if !viewModel.activeRecordingBookmarksList.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark.fill")
                                .font(.caption2)
                            Text("已打点 \(viewModel.activeRecordingBookmarksList.count)")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.orange)
                        .padding(.trailing, 2)

                        ForEach(viewModel.activeRecordingBookmarksList) { bookmark in
                            HStack(spacing: 4) {
                                Text(bookmark.formattedTimestamp)
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                Text(bookmark.label)
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.6)
                            )
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                    .fill(cardGradient)
            }
            .shadow(color: stateColor.opacity(0.08), radius: 10, x: 0, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(stateColor.opacity(0.26), lineWidth: 1)
        )
    }

    private var stageHeaderLeft: some View {
        HStack(spacing: 12) {
            RecordingPulseIndicator(
                isRecording: viewModel.isRecording,
                isPaused: viewModel.isRecordingPaused,
                elapsed: viewModel.recordingElapsed,
                statusText: isCompact ? nil : (viewModel.isRecordingPaused ? "已暂停录音" : "正在实时转录")
            )

            HStack(spacing: 6) {
                AxisAudioSpectrumMeter(
                    label: isCompact ? "麦" : "麦克风",
                    level: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                    color: .green,
                    barCount: isCompact ? 5 : 7,
                    compact: isCompact
                )
                if viewModel.captureSystemAudio {
                    AxisAudioSpectrumMeter(
                        label: isCompact ? "系" : "系统音",
                        level: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                        color: .blue,
                        barCount: isCompact ? 5 : 7,
                        compact: isCompact
                    )
                }
            }
        }
    }

    private var stageHeaderActions: some View {
        HStack(spacing: 8) {
            pauseButton
            bookmarkButton
            switchToHistoryButton
        }
    }

    private var pauseButton: some View {
        Button {
            viewModel.togglePauseRecording()
        } label: {
            Label(
                viewModel.isRecordingPaused ? "继续" : "暂停",
                systemImage: viewModel.isRecordingPaused ? "play.fill" : "pause.fill"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(viewModel.isRecordingPaused ? .orange : nil)
        .help("暂停或继续录音 (⌘⇧P)")
    }

    private var bookmarkButton: some View {
        Button {
            viewModel.addBookmarkAtCurrentTime()
        } label: {
            Label("⭐ 重点打点", systemImage: "bookmark.fill")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("在当前时间点记重点打点 (⌘B)")
    }

    private var switchToHistoryButton: some View {
        Button {
            onSwitchToHistory()
        } label: {
            Label("查看历史会议", systemImage: "clock.arrow.circlepath")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help("临时切换到历史会议列表查看往期记录")
    }

    private var liveTranscriptFeed: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "captions.bubble.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("实时转录主舞台")
                        .font(.subheadline.weight(.semibold))
                }

                AxisBadgePill(
                    text: "共 \(viewModel.liveSegments.count) 段",
                    color: .secondary
                )

                if starredCount > 0 {
                    AxisBadgePill(
                        text: "\(starredCount) 标星",
                        icon: "star.fill",
                        color: .orange,
                        prominent: true
                    )
                }

                Spacer()

                Toggle("自动跟随最新", isOn: $autoFollowLatest)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
            }
            .padding(.horizontal, isCompact ? 12 : 18)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))

            if viewModel.liveSegments.isEmpty {
                LiveListeningPlaceholderView(
                    isPaused: viewModel.isRecordingPaused,
                    captureSystemAudio: viewModel.captureSystemAudio
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(viewModel.liveSegments) { seg in
                                LiveTranscriptBubbleRow(segment: seg) {
                                    viewModel.toggleLiveSegmentStar(seg.id)
                                }
                                .id(seg.id)
                            }

                            Color.clear
                                .frame(height: 1)
                                .id("live-stage-bottom")
                        }
                        .padding(.horizontal, isCompact ? 12 : 18)
                        .padding(.vertical, 12)
                    }
                    .onChange(of: viewModel.liveSegments.count) { _, _ in
                        guard autoFollowLatest else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("live-stage-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: viewModel.liveSegments.last?.id) { _, _ in
                        guard autoFollowLatest else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("live-stage-bottom", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bottomQuickNoteBar: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: "note.text")
                    .foregroundStyle(Color.accentColor)
                Text("会中随手记")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            TextField(
                "记录关键结论、待办事项或重点提醒（停止录音生成纪要时优先采纳）...",
                text: $viewModel.liveRecordingNoteDraft,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.callout)
            .lineLimit(1...3)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
            )
        }
    }
}

private struct LiveTranscriptBubbleRow: View {
    let segment: TranscriptSegment
    let onToggleStar: () -> Void

    @State private var isHovered = false

    private var isMicrophone: Bool {
        segment.source == .microphone || segment.speakerID == "ME"
    }

    private var speakerLabel: String {
        if isMicrophone {
            return "我 · 麦克风"
        }
        return segment.speakerID.isEmpty ? "对方 · 系统音" : "\(segment.speakerID) · 系统音"
    }

    private var speakerColor: Color {
        AxisTheme.speakerColor(speakerID: segment.speakerID, source: segment.source)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            AxisSpeakerAvatar(
                displayName: speakerLabel,
                speakerID: segment.speakerID,
                source: segment.source,
                size: 28
            )
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(speakerLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(speakerColor.opacity(0.13), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(speakerColor.opacity(0.24), lineWidth: 0.6)
                        )
                        .foregroundStyle(speakerColor)

                    Text(segment.formattedTimestamp)
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.56)) {
                            onToggleStar()
                        }
                    } label: {
                        Image(systemName: segment.isStarred ? "star.fill" : "star")
                            .font(.callout)
                            .foregroundStyle(segment.isStarred ? .orange : (isHovered ? .primary : .secondary))
                            .scaleEffect(segment.isStarred ? 1.12 : 1.0)
                            .symbolEffect(.bounce, value: segment.isStarred)
                            .padding(4)
                            .background(
                                Circle()
                                    .fill(segment.isStarred ? Color.orange.opacity(0.15) : Color.primary.opacity(isHovered ? 0.06 : 0))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(segment.isStarred ? "取消重点标星" : "标记为重点语句")
                }

                Text(segment.text)
                    .font(.body)
                    .lineSpacing(2.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        segment.isStarred
                            ? Color.orange.opacity(0.08)
                            : speakerColor.opacity(isHovered ? 0.075 : 0.04)
                    )
            }
            .shadow(
                color: .black.opacity(isHovered || segment.isStarred ? 0.05 : 0.02),
                radius: 6,
                y: 2
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    segment.isStarred
                        ? Color.orange.opacity(0.38)
                        : speakerColor.opacity(isHovered ? 0.30 : 0.14),
                    lineWidth: 1
                )
        )
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}

private struct LiveListeningPlaceholderView: View {
    let isPaused: Bool
    let captureSystemAudio: Bool

    @State private var innerPulse = false
    @State private var outerPulse = false

    var body: some View {
        let tone: Color = isPaused ? .orange : Color.accentColor

        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(tone.opacity(0.16), lineWidth: 1.5)
                    .frame(width: 92, height: 92)
                    .scaleEffect(outerPulse && !isPaused ? 1.24 : 0.90)
                    .opacity(outerPulse && !isPaused ? 0.05 : 0.65)

                Circle()
                    .stroke(tone.opacity(0.28), lineWidth: 2)
                    .frame(width: 72, height: 72)
                    .scaleEffect(innerPulse && !isPaused ? 1.14 : 0.94)
                    .opacity(innerPulse && !isPaused ? 0.30 : 0.90)

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [tone.opacity(0.20), tone.opacity(0.09)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 56, height: 56)
                    .overlay(
                        Circle()
                            .strokeBorder(tone.opacity(0.32), lineWidth: 1)
                    )

                Image(systemName: isPaused ? "pause.circle.fill" : "waveform")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tone)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                    innerPulse = true
                }
                withAnimation(.easeOut(duration: 2.1).repeatForever(autoreverses: false)) {
                    outerPulse = true
                }
            }

            VStack(spacing: 10) {
                Text(isPaused ? "录音已暂停，点击右上角「继续」恢复实时转录" : "正在聆听会议发言，停顿约 1~2 秒即刻实时上屏...")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text(
                    captureSystemAudio
                        ? "已启用双轨采集：你的声音标记为蓝色「我 · 麦克风」，远端参会人标记为「对方 · 系统音」。"
                        : "当前仅采集麦克风音频，如需捕获对方声音请在停止后勾选工具栏「含系统音频」。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)

                HStack(spacing: 8) {
                    AxisBadgePill(
                        text: "我 · 麦克风",
                        icon: "mic.fill",
                        color: AxisTheme.speakerColor(speakerID: "ME", source: .microphone),
                        prominent: true
                    )
                    if captureSystemAudio {
                        AxisBadgePill(
                            text: "对方 · 系统音",
                            icon: "speaker.wave.2.fill",
                            color: AxisTheme.speakerColor(speakerID: "Speaker 1", source: .systemAudio),
                            prominent: true
                        )
                    }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 460)
            .axisSurfaceCard(
                cornerRadius: 14,
                fillOpacity: 0.85,
                borderColor: tone.opacity(0.16),
                shadowOpacity: 0.04
            )
        }
        .padding(24)
    }
}

// MARK: - Compact Floating Mini Recorder Mode

struct MiniRecorderWorkspaceView: View {
    @EnvironmentObject private var viewModel: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            miniTopBar
            Divider()

            miniCenterContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            miniBottomBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var miniTopBar: some View {
        HStack(spacing: 8) {
            RecordingPulseIndicator(
                isRecording: viewModel.isRecording,
                isPaused: viewModel.isRecordingPaused,
                elapsed: viewModel.recordingElapsed,
                statusText: viewModel.isRecording ? nil : "axis-meeting"
            )

            if viewModel.isRecording {
                HStack(spacing: 4) {
                    AxisAudioSpectrumMeter(
                        label: "麦",
                        level: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                        color: .green,
                        barCount: 5,
                        compact: true
                    )
                    if viewModel.captureSystemAudio {
                        AxisAudioSpectrumMeter(
                            label: "系",
                            level: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                            color: .blue,
                            barCount: 5,
                            compact: true
                        )
                    }
                }
            }

            Spacer(minLength: 4)

            Button {
                viewModel.toggleMiniWindowMode()
            } label: {
                Label("展开完整窗口", systemImage: "pip.exit")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("展开完整窗口 (⌘⇧M)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private var miniCenterContent: some View {
        if viewModel.isRecording {
            if viewModel.liveSegments.isEmpty {
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill((viewModel.isRecordingPaused ? Color.orange : Color.accentColor).opacity(0.12))
                            .frame(width: 44, height: 44)
                        Image(systemName: viewModel.isRecordingPaused ? "pause.circle" : "waveform")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(viewModel.isRecordingPaused ? .orange : Color.accentColor)
                    }
                    Text(viewModel.isRecordingPaused ? "录音已暂停" : "正在聆听会议发言，停顿 1~2 秒实时上屏...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(viewModel.liveSegments) { seg in
                                miniSubtitleRow(seg)
                                    .id(seg.id)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("mini-live-bottom")
                        }
                        .padding(10)
                    }
                    .onChange(of: viewModel.liveSegments.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("mini-live-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: viewModel.liveSegments.last?.id) { _, _ in
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("mini-live-bottom", anchor: .bottom)
                        }
                    }
                }
            }
        } else {
            VStack(spacing: 14) {
                if viewModel.isBusy {
                    ProgressView()
                        .controlSize(.regular)
                    Text(viewModel.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                    Button("取消") {
                        viewModel.cancelActiveTask()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        viewModel.toggleRecording()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "record.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                            Text("开始录音")
                                .font(.headline.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 11)
                        .background(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.95, green: 0.24, blue: 0.25),
                                    Color(red: 0.80, green: 0.13, blue: 0.22)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                        )
                        .shadow(color: Color.red.opacity(0.32), radius: 10, x: 0, y: 4)
                    }
                    .buttonStyle(.plain)

                    Toggle("同时捕获系统音频（对方声音）", isOn: $viewModel.captureSystemAudio)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
        }
    }

    private func miniSubtitleRow(_ seg: TranscriptSegment) -> some View {
        let isMic = seg.source == .microphone || seg.speakerID == "ME"
        let speakerColor = AxisTheme.speakerColor(speakerID: seg.speakerID, source: seg.source)
        let tagLabel = isMic ? "我" : (seg.speakerID.isEmpty ? "对方" : seg.speakerID)

        return HStack(alignment: .top, spacing: 7) {
            AxisSpeakerAvatar(
                displayName: tagLabel,
                speakerID: seg.speakerID,
                source: seg.source,
                size: 18
            )
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(tagLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(speakerColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(speakerColor)
                    Text(seg.formattedTimestamp)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(seg.text)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.58)) {
                    viewModel.toggleLiveSegmentStar(seg.id)
                }
            } label: {
                Image(systemName: seg.isStarred ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(seg.isStarred ? .orange : .secondary)
                    .symbolEffect(.bounce, value: seg.isStarred)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            (seg.isStarred ? Color.orange.opacity(0.09) : speakerColor.opacity(0.055)),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    seg.isStarred ? Color.orange.opacity(0.32) : speakerColor.opacity(0.16),
                    lineWidth: 0.8
                )
        )
    }

    private var miniBottomBar: some View {
        VStack(spacing: 7) {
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
                        Label("⭐ 打点", systemImage: "bookmark.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        viewModel.toggleRecording()
                    } label: {
                        Label("停止", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Image(systemName: "note.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("会中随手记...", text: $viewModel.liveRecordingNoteDraft)
                    .textFieldStyle(.plain)
                    .font(.caption)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}

// MARK: - Shared Recording Pulse Indicator

private struct RecordingPulseIndicator: View {
    let isRecording: Bool
    let isPaused: Bool
    let elapsed: TimeInterval
    let statusText: String?

    @State private var pulseActive = false

    var body: some View {
        HStack(spacing: 7) {
            if !isRecording {
                Image(systemName: "waveform.circle.fill")
                    .foregroundStyle(Color.accentColor)
                if let statusText {
                    Text(statusText)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                }
            } else if isPaused {
                Circle()
                    .fill(.orange)
                    .frame(width: 9, height: 9)
                Text("已暂停")
                    .font(.caption2.bold())
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.15), in: Capsule())
                Text(TranscriptSegment.formatTime(elapsed))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.orange)
            } else {
                ZStack {
                    Circle()
                        .fill(.red.opacity(0.32))
                        .frame(width: 16, height: 16)
                        .scaleEffect(pulseActive ? 1.25 : 0.75)
                    Circle()
                        .fill(.red)
                        .frame(width: 9, height: 9)
                }
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                        pulseActive = true
                    }
                }
                .onDisappear {
                    pulseActive = false
                }

                if let statusText {
                    Text(statusText)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }

                Text(TranscriptSegment.formatTime(elapsed))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.red)
            }
        }
    }
}
