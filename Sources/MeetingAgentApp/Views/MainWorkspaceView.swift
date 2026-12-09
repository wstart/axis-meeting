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
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索会议标题或内容...", text: $viewModel.searchQuery)
                    .textFieldStyle(.plain)
                if !viewModel.searchQuery.isEmpty {
                    Button {
                        viewModel.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            if viewModel.filteredMeetings.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "waveform.badge.mic")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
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
                    .padding(.horizontal, 16)

                    if viewModel.searchQuery.isEmpty {
                        Button("加载示例会议") {
                            viewModel.createSampleMeeting()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $viewModel.selectedMeetingID) {
                    ForEach(viewModel.filteredMeetings) { meeting in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(meeting.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)

                            if let summary = meeting.minutes?.oneLineSummary.trimmingCharacters(in: .whitespacesAndNewlines),
                               !summary.isEmpty {
                                Text(summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }

                            HStack(spacing: 6) {
                                Text(meeting.createdAt.formatted(date: .numeric, time: .shortened))
                                    .lineLimit(1)
                                Text("·")
                                Text(TranscriptSegment.formatTime(meeting.duration))
                                Spacer(minLength: 4)
                                if meeting.minutes != nil {
                                    Image(systemName: "sparkles")
                                        .foregroundStyle(.blue)
                                        .help("已生成离线纪要")
                                }
                                if meeting.lastExportedMarkdownPath != nil {
                                    Image(systemName: "doc.text.fill")
                                        .foregroundStyle(.green)
                                        .help("已导出 Markdown")
                                }
                                if !meeting.bookmarks.isEmpty {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(.orange)
                                        .help("包含 \(meeting.bookmarks.count) 个重点打点")
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(meeting.title)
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
            HStack(spacing: 10) {
                Button {
                    viewModel.createSampleMeeting()
                } label: {
                    Label("新建示例", systemImage: "plus.circle")
                        .font(.caption)
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)

                Button {
                    viewModel.exportAllMeetingsToDefaultDirectory()
                } label: {
                    Label("全部导出", systemImage: "square.and.arrow.up.on.square")
                        .font(.caption)
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.meetings.isEmpty)
                .help("将所有本地会议记录批量导出为 Markdown (⌘⇧E)")

                Spacer(minLength: 4)
                Text("共 \(viewModel.meetings.count) 场")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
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
                        ContentUnavailableView(
                            "选择或开始一场会议",
                            systemImage: "mic.badge.plus",
                            description: Text("支持直接拖入本地音频文件 · 纯原生 Swift 离线语音转写、本地/云端大模型纪要生成与 Markdown 导出。")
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

                    AudioLevelMeterPair(
                        micLevel: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                        systemLevel: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                        captureSystemAudio: viewModel.captureSystemAudio,
                        barWidth: isNarrow ? 34 : 52
                    )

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
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 4)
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
                .shadow(radius: 3)
            }
        }
        .padding(.bottom, 16)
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
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var topStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    (viewModel.isRecordingPaused ? Color.orange : Color.red).opacity(0.24),
                    lineWidth: 1
                )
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

            AudioLevelMeterPair(
                micLevel: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                systemLevel: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                captureSystemAudio: viewModel.captureSystemAudio,
                barWidth: isCompact ? 38 : 54
            )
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
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "captions.bubble.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("实时转录主舞台")
                        .font(.subheadline.weight(.semibold))
                }

                Text("共 \(viewModel.liveSegments.count) 段")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if starredCount > 0 {
                    Label("\(starredCount) 标星", systemImage: "star.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.14), in: Capsule())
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
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 1)
            )
        }
    }
}

private struct LiveTranscriptBubbleRow: View {
    let segment: TranscriptSegment
    let onToggleStar: () -> Void

    private var isMicrophone: Bool {
        segment.source == .microphone || segment.speakerID == "ME"
    }

    private var speakerLabel: String {
        if isMicrophone {
            return "我 · 麦克风"
        }
        return segment.speakerID.isEmpty ? "对方 · 系统音" : "\(segment.speakerID) · 系统音"
    }

    private var accentColor: Color {
        isMicrophone ? .blue : .purple
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accentColor)
                .frame(width: 3.5)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(segment.formattedTimestamp)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Text(speakerLabel)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(accentColor)

                    Spacer()

                    Button {
                        onToggleStar()
                    } label: {
                        Image(systemName: segment.isStarred ? "star.fill" : "star")
                            .font(.callout)
                            .foregroundStyle(segment.isStarred ? .orange : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(segment.isStarred ? "取消重点标星" : "标记为重点语句")
                }

                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            (segment.isStarred ? Color.orange.opacity(0.08) : accentColor.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    segment.isStarred ? Color.orange.opacity(0.35) : accentColor.opacity(0.14),
                    lineWidth: 1
                )
        )
    }
}

private struct LiveListeningPlaceholderView: View {
    let isPaused: Bool
    let captureSystemAudio: Bool
    @State private var animateRing = false

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.accentColor.opacity(0.18), lineWidth: 2)
                    .frame(width: 72, height: 72)
                    .scaleEffect(animateRing && !isPaused ? 1.18 : 0.92)
                    .opacity(animateRing && !isPaused ? 0.35 : 0.9)

                Circle()
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 56, height: 56)

                Image(systemName: isPaused ? "pause.circle.fill" : "waveform")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(isPaused ? .orange : Color.accentColor)
            }
            .onAppear {
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    animateRing = true
                }
            }

            Text(isPaused ? "录音已暂停，点击右上角「继续」恢复实时转录" : "正在聆听会议发言，停顿约 1~2 秒即刻实时上屏...")
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(
                captureSystemAudio
                    ? "已启用双轨采集：你的声音标记为蓝色「我 · 麦克风」，远端参会人标记为紫色「对方 · 系统音」。"
                    : "当前仅采集麦克风音频，如需捕获对方声音请在停止后勾选工具栏「含系统音频」。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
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
                AudioLevelMeterPair(
                    micLevel: viewModel.isRecordingPaused ? 0 : viewModel.micLevel,
                    systemLevel: viewModel.isRecordingPaused ? 0 : viewModel.systemLevel,
                    captureSystemAudio: viewModel.captureSystemAudio,
                    barWidth: 32,
                    compactLabels: true
                )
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
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    @ViewBuilder
    private var miniCenterContent: some View {
        if viewModel.isRecording {
            if viewModel.liveSegments.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: viewModel.isRecordingPaused ? "pause.circle" : "waveform")
                        .font(.title2)
                        .foregroundStyle(viewModel.isRecordingPaused ? .orange : Color.accentColor)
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
            VStack(spacing: 12) {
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
                        Label("开始录音", systemImage: "record.circle.fill")
                            .font(.headline)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)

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
        let tagColor: Color = isMic ? .blue : .purple
        let tagLabel = isMic ? "我" : (seg.speakerID.isEmpty ? "对方" : seg.speakerID)

        return HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(seg.formattedTimestamp)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(tagLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(tagColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(tagColor)
                }
                Text(seg.text)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            Button {
                viewModel.toggleLiveSegmentStar(seg.id)
            } label: {
                Image(systemName: seg.isStarred ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(seg.isStarred ? .orange : .secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            (seg.isStarred ? Color.orange.opacity(0.08) : tagColor.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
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
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }
}

// MARK: - Shared Recording Pulse & Audio Level Components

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

private struct AudioLevelMeterPair: View {
    let micLevel: Float
    let systemLevel: Float
    let captureSystemAudio: Bool
    var barWidth: CGFloat = 52
    var compactLabels: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            levelMeter(label: compactLabels ? "麦" : "麦克风", level: micLevel, color: .green)
            if captureSystemAudio {
                levelMeter(label: compactLabels ? "系" : "系统音", level: systemLevel, color: .blue)
            }
        }
    }

    private func levelMeter(label: String, level: Float, color: Color) -> some View {
        HStack(spacing: 4) {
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
            .frame(width: barWidth, height: 6)
        }
    }
}
