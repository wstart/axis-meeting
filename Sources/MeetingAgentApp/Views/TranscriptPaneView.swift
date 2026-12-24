import AppKit
import MeetingAgentCore
import SwiftUI

struct TranscriptPaneView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @EnvironmentObject private var playback: AudioPlaybackController
    let record: MeetingRecord

    // Title & Speaker Rename
    @State private var loadedRecordID: UUID?
    @State private var editingTitle: String = ""
    @FocusState private var isTitleFocused: Bool
    @State private var isTitleHovered: Bool = false
    @State private var editingSpeakerID: String?
    @State private var speakerAliasDraft: String = ""

    // Audio Scrubbing
    @State private var isScrubbing: Bool = false
    @State private var scrubValue: TimeInterval = 0

    // In-pane Filter & Search
    @State private var selectedRecordingPartIndex: Int?
    @State private var selectedSpeakerFilter: String?
    @State private var onlyStarred: Bool = false
    @State private var transcriptFilterText: String = ""

    // Notes & Bookmarks Disclosure
    @State private var isNotesExpanded: Bool = false
    @State private var notesDraft: String = ""
    @FocusState private var isNotesFocused: Bool
    @State private var isAddingBookmark: Bool = false
    @State private var newBookmarkLabel: String = ""
    @State private var newBookmarkTimeText: String = ""

    // Segment Inline Edit & Hover
    @State private var hoveredSegmentID: UUID?
    @State private var editingSegmentID: UUID?
    @State private var editingSegmentText: String = ""

    private let playbackRates: [Float] = [1.0, 1.25, 1.5, 2.0]

    private var recordingParts: [RecordingSegmentPart] {
        record.effectiveRecordingParts
    }

    private var sortedSegments: [TranscriptSegment] {
        record.segments.sorted { $0.startTime < $1.startTime }
    }

    private var filteredSegments: [TranscriptSegment] {
        let baseSegments: [TranscriptSegment]
        if let partIdx = selectedRecordingPartIndex,
           let targetPart = recordingParts.first(where: { $0.index == partIdx }) {
            baseSegments = record.segments(in: targetPart).sorted { $0.startTime < $1.startTime }
        } else {
            baseSegments = sortedSegments
        }

        let query = transcriptFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        return baseSegments.filter { seg in
            if let speaker = selectedSpeakerFilter, seg.speakerID != speaker {
                return false
            }
            if onlyStarred && !seg.isStarred {
                return false
            }
            if !query.isEmpty {
                let speakerName = record.resolvedSpeakerName(for: seg.speakerID)
                let matchesText = seg.text.localizedCaseInsensitiveContains(query)
                let matchesSpeaker = speakerName.localizedCaseInsensitiveContains(query)
                if !matchesText && !matchesSpeaker {
                    return false
                }
            }
            return true
        }
    }

    private var candidateSpeakerIDs: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in ["ME", "Speaker 1", "Speaker 2", "Speaker 3"] + record.uniqueSpeakerIDs {
            if seen.insert(id).inserted {
                result.append(id)
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection

            if let audioPath = record.audioFilePath {
                Divider()
                audioPlayerBar(audioPath: audioPath)
            }

            Divider()
            notesAndBookmarksSection

            Divider()
            filterAndSearchSection

            if recordingParts.count >= 2 {
                Divider()
                recordingPartsNavigatorBar
            }

            Divider()
            transcriptListSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            syncFromRecord(initial: true)
        }
        .onChange(of: record.id) { _, _ in
            syncFromRecord(initial: true)
        }
        .onChange(of: record.title) { _, newTitle in
            if !isTitleFocused && editingTitle != newTitle {
                editingTitle = newTitle
            }
        }
        .onChange(of: record.userNotes) { _, newNotes in
            if !isNotesFocused && notesDraft != newNotes {
                notesDraft = newNotes
            }
        }
        .sheet(isPresented: Binding(
            get: { editingSpeakerID != nil },
            set: { if !$0 { editingSpeakerID = nil } }
        )) {
            speakerRenameSheet
        }
    }

    // MARK: - Header (Auto-save Title & Metadata)

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("会议主题", text: $editingTitle)
                    .font(.title3.bold())
                    .textFieldStyle(.plain)
                    .focused($isTitleFocused)
                    .onSubmit {
                        commitTitleIfNeeded()
                    }
                    .onChange(of: isTitleFocused) { _, focused in
                        if !focused {
                            commitTitleIfNeeded()
                        }
                    }

                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isTitleFocused ? Color.accentColor : .secondary)
                    .opacity((isTitleHovered || isTitleFocused) ? 0.9 : 0.28)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                    .fill(
                        isTitleFocused
                            ? Color.accentColor.opacity(0.06)
                            : (isTitleHovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                    .strokeBorder(
                        isTitleFocused
                            ? Color.accentColor.opacity(0.35)
                            : (isTitleHovered ? Color.primary.opacity(0.09) : Color.clear),
                        lineWidth: 1
                    )
            )
            .onHover { hovering in
                isTitleHovered = hovering
            }
            .animation(.easeOut(duration: 0.14), value: isTitleHovered || isTitleFocused)
            .padding(.horizontal, -8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    AxisBadgePill(
                        text: record.createdAt.formatted(date: .abbreviated, time: .shortened),
                        icon: "calendar",
                        color: .secondary
                    )
                    AxisBadgePill(
                        text: TranscriptSegment.formatTime(record.duration),
                        icon: "clock",
                        color: .secondary
                    )
                    AxisBadgePill(
                        text: "\(record.segments.count) 段",
                        icon: "text.bubble",
                        color: .blue
                    )
                    if recordingParts.count >= 2 {
                        AxisBadgePill(
                            text: "\(recordingParts.count) 个录音分段",
                            icon: "rectangle.split.3x1",
                            color: .teal,
                            prominent: true
                        )
                    }
                    if record.segments.contains(where: \.isStarred) {
                        AxisBadgePill(
                            text: "\(record.segments.filter(\.isStarred).count) 标星",
                            icon: "star.fill",
                            color: .orange,
                            prominent: true
                        )
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Embedded Native Audio Playback Bar

    private func audioPlayerBar(audioPath: String) -> some View {
        let isLoaded = playback.loadedFilePath == audioPath
        let isPlayingCurrent = isLoaded && playback.isPlaying
        let totalDuration = max(isLoaded && playback.duration > 0 ? playback.duration : record.duration, 1.0)
        let displayedTime = isScrubbing
            ? scrubValue
            : (isLoaded ? min(playback.currentTime, totalDuration) : 0)

        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    playback.togglePlayPause(path: audioPath)
                } label: {
                    ZStack {
                        Circle()
                            .fill(AxisTheme.brandGradient)
                            .frame(width: 28, height: 28)
                            .shadow(
                                color: Color.accentColor.opacity(isPlayingCurrent ? 0.35 : 0.18),
                                radius: isPlayingCurrent ? 5 : 2.5,
                                x: 0,
                                y: 1.5
                            )
                        Image(systemName: isPlayingCurrent ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: isPlayingCurrent ? 0 : 1)
                    }
                }
                .buttonStyle(.plain)
                .help(isPlayingCurrent ? "暂停回放" : "播放会议原声")

                Text("\(TranscriptSegment.formatTime(displayedTime)) / \(TranscriptSegment.formatTime(totalDuration))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.045), in: Capsule())

                Slider(
                    value: Binding(
                        get: { displayedTime },
                        set: { newVal in
                            scrubValue = newVal
                        }
                    ),
                    in: 0...totalDuration,
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if !editing {
                            playback.seek(to: scrubValue, path: audioPath, autoPlay: isPlayingCurrent)
                        }
                    }
                )
                .controlSize(.small)
                .tint(Color.accentColor)
            }

            ViewThatFits(in: .horizontal) {
                // 宽屏单行排版
                HStack(spacing: 6) {
                    playbackRatePills(pillHorizontalPadding: 7, spacing: 3)
                    Spacer(minLength: 8)
                    revealAudioButton
                    retranscribeButton(title: "重新转写")
                }

                // 小屏紧凑排版（320~420pt）
                HStack(spacing: 4) {
                    playbackRatePills(pillHorizontalPadding: 5, spacing: 2)
                    Spacer(minLength: 4)
                    revealAudioButton
                    retranscribeButton(title: "重转")
                }

                // 超窄兜底排版（倍速下拉 + 图标按钮）
                HStack(spacing: 6) {
                    Menu {
                        ForEach(playbackRates, id: \.self) { rate in
                            Button(formatRate(rate)) {
                                playback.setRate(rate)
                            }
                        }
                    } label: {
                        Label(formatRate(playback.playbackRate), systemImage: "speedometer")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    Spacer(minLength: 4)
                    revealAudioButton
                    retranscribeButton(title: nil)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .axisSurfaceCard(
            cornerRadius: 10,
            fillOpacity: 0.96,
            borderColor: isPlayingCurrent ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.08),
            shadowOpacity: 0.03
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func playbackRatePills(pillHorizontalPadding: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(playbackRates, id: \.self) { rate in
                let isSelected = abs(playback.playbackRate - rate) < 0.01
                Button {
                    playback.setRate(rate)
                } label: {
                    Text(formatRate(rate))
                        .font(.caption2.monospacedDigit().weight(isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, pillHorizontalPadding)
                        .padding(.vertical, 2.5)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.18) : Color.clear,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.35) : Color.clear,
                                    lineWidth: 0.75
                                )
                        )
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    private var revealAudioButton: some View {
        Button {
            viewModel.revealAudioFileInFinder(for: record)
        } label: {
            Image(systemName: "folder")
                .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .fixedSize()
        .help("在 Finder 中显示原音频文件")
    }

    private func retranscribeButton(title: String?) -> some View {
        Button {
            viewModel.triggerRetranscribe()
        } label: {
            if let title {
                Label(title, systemImage: "arrow.clockwise")
                    .font(.caption)
                    .lineLimit(1)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.caption)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .fixedSize()
        .disabled(viewModel.isBusy || viewModel.isRecording)
        .help("使用当前语音引擎重新离线转写该音频")
    }

    private func formatRate(_ rate: Float) -> String {
        if rate == 1.25 { return "1.25x" }
        return String(format: "%.1fx", rate)
    }

    // MARK: - Collapsible Notes & Bookmarks Disclosure

    private var notesAndBookmarksSection: some View {
        DisclosureGroup(isExpanded: $isNotesExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                // 随手记编辑区
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("会中随手记（生成纪要时作为重点上下文）")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if notesDraft != record.userNotes {
                            Button("保存笔记") {
                                commitNotesIfNeeded()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                        }
                    }

                    TextEditor(text: $notesDraft)
                        .font(.callout)
                        .frame(minHeight: 58, maxHeight: 88)
                        .padding(4)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                        .focused($isNotesFocused)
                        .onChange(of: isNotesFocused) { _, focused in
                            if !focused {
                                commitNotesIfNeeded()
                            }
                        }
                }

                // 重点打点胶囊区
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("重点时刻打点")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            let currentTS = (playback.loadedFilePath == record.audioFilePath && playback.currentTime > 0)
                                ? playback.currentTime
                                : 0
                            newBookmarkTimeText = TranscriptSegment.formatTime(currentTS)
                            newBookmarkLabel = ""
                            isAddingBookmark.toggle()
                        } label: {
                            Label("+ 打点", systemImage: "plus")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    if isAddingBookmark {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                TextField("00:00", text: $newBookmarkTimeText)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 66)
                                TextField("打点备注（如：敲定上线时间）", text: $newBookmarkLabel)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                    .frame(minWidth: 150)
                                    .onSubmit { submitNewBookmark() }
                                Button("添加") {
                                    submitNewBookmark()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .fixedSize()
                                Button("取消") {
                                    isAddingBookmark = false
                                }
                                .controlSize(.small)
                                .fixedSize()
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    TextField("00:00", text: $newBookmarkTimeText)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.caption.monospacedDigit())
                                        .frame(width: 62)
                                    TextField("打点备注", text: $newBookmarkLabel)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.caption)
                                        .onSubmit { submitNewBookmark() }
                                }
                                HStack(spacing: 6) {
                                    Spacer()
                                    Button("取消") {
                                        isAddingBookmark = false
                                    }
                                    .controlSize(.small)
                                    Button("添加") {
                                        submitNewBookmark()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    if record.bookmarks.isEmpty {
                        Text("暂无重点打点，录音时按 ⌘B 或点击「+ 打点」记录关键时间点。")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(record.bookmarks.sorted { $0.timestamp < $1.timestamp }) { bm in
                                    HStack(spacing: 4) {
                                        Button {
                                            if let audioPath = record.audioFilePath {
                                                playback.seek(to: bm.timestamp, path: audioPath, autoPlay: true)
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: "bookmark.fill")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(.orange)
                                                Text(bm.formattedTimestamp)
                                                    .font(.caption2.monospacedDigit().bold())
                                                Text(bm.label.isEmpty ? "重点标记" : bm.label)
                                                    .font(.caption2)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .help(record.audioFilePath != nil ? "点击跳转到 \(bm.formattedTimestamp) 播放" : bm.label)

                                        Button {
                                            viewModel.removeBookmark(bm.id)
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help("删除该打点")
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.orange.opacity(0.12), in: Capsule())
                                }
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "note.text.badge.plus")
                    .foregroundStyle(.orange)
                Text("会中随手记与重点打点")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if !record.bookmarks.isEmpty {
                    Text("\(record.bookmarks.count) 处打点")
                        .font(.caption2)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                }
                if !record.userNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("含笔记")
                        .font(.caption2)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.blue.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - Speaker Filter & In-Pane Search Bar

    private var filterAndSearchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 参会人胶囊栏 + 只看标星
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        selectedSpeakerFilter = nil
                    } label: {
                        Text("全部")
                            .font(.caption.weight(selectedSpeakerFilter == nil ? .semibold : .regular))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                selectedSpeakerFilter == nil
                                    ? Color.accentColor.opacity(0.2)
                                    : Color.secondary.opacity(0.1),
                                in: Capsule()
                            )
                            .foregroundStyle(selectedSpeakerFilter == nil ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)

                    ForEach(record.uniqueSpeakerIDs, id: \.self) { speakerID in
                        let isSelected = selectedSpeakerFilter == speakerID
                        let speakerSource: AudioTrackSource = speakerID == "ME" ? .microphone : .systemAudio
                        let speakerColor = AxisTheme.speakerColor(speakerID: speakerID, source: speakerSource)
                        HStack(spacing: 5) {
                            Button {
                                selectedSpeakerFilter = isSelected ? nil : speakerID
                            } label: {
                                HStack(spacing: 5) {
                                    AxisSpeakerAvatar(
                                        displayName: record.resolvedSpeakerName(for: speakerID),
                                        speakerID: speakerID,
                                        source: speakerSource,
                                        size: 16
                                    )
                                    Text(record.resolvedSpeakerName(for: speakerID))
                                        .font(.caption.weight(isSelected ? .semibold : .medium))
                                }
                            }
                            .buttonStyle(.plain)
                            .help(isSelected ? "取消只看该说话人" : "只看「\(record.resolvedSpeakerName(for: speakerID))」发言")

                            Button {
                                editingSpeakerID = speakerID
                                speakerAliasDraft = record.resolvedSpeakerName(for: speakerID)
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(2)
                            }
                            .buttonStyle(.plain)
                            .help("重命名说话人（导出 Markdown 时全局生效）")
                        }
                        .padding(.leading, 5)
                        .padding(.trailing, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            isSelected ? speakerColor.opacity(0.18) : speakerColor.opacity(0.08),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    speakerColor.opacity(isSelected ? 0.42 : 0.16),
                                    lineWidth: 0.75
                                )
                        )
                        .foregroundStyle(isSelected ? speakerColor : .primary)
                    }

                    Button {
                        onlyStarred.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: onlyStarred ? "star.fill" : "star")
                                .font(.caption2)
                            Text("只看标星")
                                .font(.caption.weight(onlyStarred ? .semibold : .regular))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            onlyStarred ? Color.orange.opacity(0.22) : Color.secondary.opacity(0.1),
                            in: Capsule()
                        )
                        .foregroundStyle(onlyStarred ? .orange : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            // 页内实时过滤与高亮搜索框
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索逐字稿关键词...", text: $transcriptFilterText)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .frame(minWidth: 60)
                if !transcriptFilterText.isEmpty || selectedSpeakerFilter != nil || onlyStarred || selectedRecordingPartIndex != nil {
                    Text("\(filteredSegments.count)/\(record.segments.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                if !transcriptFilterText.isEmpty {
                    Button {
                        transcriptFilterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.85),
                in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8)
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var recordingPartsNavigatorBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    let isAllSelected = selectedRecordingPartIndex == nil
                    Button {
                        selectedRecordingPartIndex = nil
                    } label: {
                        Text("全部分段 (\(recordingParts.count))")
                            .font(.caption.weight(isAllSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Group {
                                    if isAllSelected {
                                        Capsule().fill(AxisTheme.brandGradient)
                                    } else {
                                        Capsule().fill(Color.secondary.opacity(0.10))
                                    }
                                }
                            )
                            .foregroundStyle(isAllSelected ? Color.white : .primary)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()

                    ForEach(recordingParts) { part in
                        let isSelected = selectedRecordingPartIndex == part.index
                        Button {
                            selectedRecordingPartIndex = part.index
                            if let audioPath = record.audioFilePath {
                                playback.seek(to: part.startTime, path: audioPath, autoPlay: false)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text("分段 \(part.index) · \(part.formattedTimeRange)")
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .monospacedDigit()
                                    .lineLimit(1)

                                Text("\(part.characterCount)字")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        isSelected ? Color.white.opacity(0.22) : Color.teal.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(isSelected ? Color.white : .teal)
                            }
                            .padding(.leading, 9)
                            .padding(.trailing, 7)
                            .padding(.vertical, 3.5)
                            .background(
                                Group {
                                    if isSelected {
                                        Capsule().fill(AxisTheme.brandGradient)
                                    } else {
                                        Capsule().fill(Color.teal.opacity(0.08))
                                    }
                                }
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? Color.clear : Color.teal.opacity(0.22),
                                        lineWidth: 0.75
                                    )
                            )
                            .foregroundStyle(isSelected ? Color.white : .primary)
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help(record.audioFilePath != nil ? "切换到分段 \(part.index) 并定位到 \(part.formattedTimeRange)" : "切换到分段 \(part.index)")
                    }
                }
                .padding(.vertical, 1)
            }
            .fixedSize(horizontal: false, vertical: true)

            Button {
                viewModel.splitSelectedMeetingIntoPartRecords()
            } label: {
                Label("拆分为独立会议", systemImage: "scissors")
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .fixedSize()
            .help("当前会议字数/时长较多，可将各录音分段一键拆分为侧边栏中独立的会议记录与分段音频")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.teal.opacity(0.035))
    }

    // MARK: - Transcript Timeline & In-Place Segment Cards

    @ViewBuilder
    private var transcriptListSection: some View {
        if record.segments.isEmpty {
            ContentUnavailableView(
                "暂无逐字稿",
                systemImage: "text.alignleft",
                description: Text("录音结束或导入本地音频后，离线转写结果将显示在这里。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredSegments.isEmpty {
            ContentUnavailableView(
                "无匹配的逐字稿段落",
                systemImage: "line.3.horizontal.decrease.circle",
                description: Text("请调整说话人筛选、标星过滤或页内搜索词。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(filteredSegments) { seg in
                        segmentCard(seg)
                    }
                }
                .padding(12)
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func segmentCard(_ seg: TranscriptSegment) -> some View {
        let isAudioMatched = record.audioFilePath == nil || playback.loadedFilePath == record.audioFilePath
        let isActivePlaying = playback.isPlaying
            && isAudioMatched
            && playback.currentTime >= seg.startTime
            && playback.currentTime <= max(seg.endTime, seg.startTime + 0.4)
        let isHovered = hoveredSegmentID == seg.id
        let isEditing = editingSegmentID == seg.id
        let speakerName = record.resolvedSpeakerName(for: seg.speakerID)
        let speakerColor = AxisTheme.speakerColor(speakerID: seg.speakerID, source: seg.source)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AxisSpeakerAvatar(
                    displayName: speakerName,
                    speakerID: seg.speakerID,
                    source: seg.source,
                    size: 22
                )
                segmentSpeakerMenu(seg: seg, speakerName: speakerName, speakerColor: speakerColor)
                segmentTimestampButton(seg: seg, isActivePlaying: isActivePlaying)
                Spacer()
                if seg.isStarred || isHovered || isEditing {
                    segmentQuickActions(seg: seg, isEditing: isEditing)
                        .transition(.opacity)
                }
            }

            segmentCardBody(seg: seg, isEditing: isEditing)
        }
        .padding(11)
        .background(segmentCardBackground(isActivePlaying: isActivePlaying, isStarred: seg.isStarred))
        .overlay(segmentCardBorder(isActivePlaying: isActivePlaying, isStarred: seg.isStarred, isHovered: isHovered))
        .overlay(alignment: .leading) {
            if isActivePlaying {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(AxisTheme.brandGradient)
                    .frame(width: 3.5)
                    .padding(.vertical, 6)
                    .padding(.leading, 1.5)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isActivePlaying)
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .animation(.easeInOut(duration: 0.18), value: seg.isStarred)
        .onHover { hovering in
            if hovering {
                hoveredSegmentID = seg.id
            } else if hoveredSegmentID == seg.id {
                hoveredSegmentID = nil
            }
        }
        .contextMenu {
            segmentContextMenu(seg: seg)
        }
    }

    private func segmentSpeakerMenu(
        seg: TranscriptSegment,
        speakerName: String,
        speakerColor: Color
    ) -> some View {
        Menu {
            Section("改派本段说话人") {
                ForEach(candidateSpeakerIDs, id: \.self) { candidateID in
                    Button {
                        viewModel.updateSegmentSpeaker(segmentID: seg.id, newSpeakerID: candidateID)
                    } label: {
                        HStack {
                            Text(record.resolvedSpeakerName(for: candidateID))
                            if candidateID == seg.speakerID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Divider()
            Button("重命名「\(speakerName)」...") {
                editingSpeakerID = seg.speakerID
                speakerAliasDraft = speakerName
            }
        } label: {
            HStack(spacing: 3.5) {
                Text(speakerName)
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .opacity(0.75)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(speakerColor.opacity(0.11), in: Capsule())
            .foregroundStyle(speakerColor)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func segmentTimestampButton(seg: TranscriptSegment, isActivePlaying: Bool) -> some View {
        Button {
            if let audioPath = record.audioFilePath {
                playback.seek(to: seg.startTime, path: audioPath, autoPlay: true)
            }
        } label: {
            HStack(spacing: 4) {
                if record.audioFilePath != nil {
                    if isActivePlaying {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .symbolEffect(.variableColor.iterative, isActive: isActivePlaying)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8))
                    }
                }
                Text(seg.formattedTimestamp)
                    .font(.caption.monospacedDigit().weight(isActivePlaying ? .semibold : .regular))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Group {
                    if isActivePlaying {
                        Capsule().fill(AxisTheme.brandGradient)
                    } else {
                        Capsule().fill(Color.primary.opacity(0.055))
                    }
                }
            )
            .foregroundStyle(isActivePlaying ? Color.white : .secondary)
            .shadow(
                color: isActivePlaying ? Color.accentColor.opacity(0.28) : .clear,
                radius: 4,
                x: 0,
                y: 1
            )
        }
        .buttonStyle(.plain)
        .disabled(record.audioFilePath == nil)
        .help(record.audioFilePath != nil ? "点击跳至 \(seg.formattedTimestamp) 播放" : seg.formattedTimestamp)
    }

    private func segmentQuickActions(seg: TranscriptSegment, isEditing: Bool) -> some View {
        HStack(spacing: 5) {
            Button {
                viewModel.toggleSegmentStar(segmentID: seg.id)
            } label: {
                Image(systemName: seg.isStarred ? "star.fill" : "star")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(seg.isStarred ? .orange : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        seg.isStarred ? Color.orange.opacity(0.14) : Color.primary.opacity(0.05),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .help(seg.isStarred ? "取消标星" : "标记为重点段落")

            Button {
                if isEditing {
                    editingSegmentID = nil
                } else {
                    startEditingSegment(seg)
                }
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isEditing ? Color.accentColor : .secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        isEditing ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .help("原地校对编辑文字（也可双击正文）")
        }
    }

    @ViewBuilder
    private func segmentCardBody(seg: TranscriptSegment, isEditing: Bool) -> some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 6) {
                TextField("校对本段逐字稿...", text: $editingSegmentText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.body)
                    .lineLimit(2...8)
                    .onSubmit {
                        commitSegmentEdit(segmentID: seg.id)
                    }

                HStack(spacing: 6) {
                    Spacer()
                    Button("取消") {
                        editingSegmentID = nil
                    }
                    .controlSize(.mini)

                    Button("保存") {
                        commitSegmentEdit(segmentID: seg.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }
        } else {
            Text(highlightedSegmentText(seg.text, query: transcriptFilterText))
                .font(.body)
                .lineSpacing(2.5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    startEditingSegment(seg)
                }
        }
    }

    private func segmentCardBackground(isActivePlaying: Bool, isStarred: Bool) -> some View {
        let fillColor: Color = isActivePlaying
            ? Color.accentColor.opacity(0.075)
            : (isStarred ? Color.orange.opacity(0.035) : Color(nsColor: .controlBackgroundColor))
        let shadowColor: Color = isStarred
            ? Color.orange.opacity(0.10)
            : (isActivePlaying ? Color.accentColor.opacity(0.08) : Color.black.opacity(0.03))
        let shadowRadius: CGFloat = (isActivePlaying || isStarred) ? 6 : 3

        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(fillColor)
            .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: 1.5)
    }

    private func segmentCardBorder(isActivePlaying: Bool, isStarred: Bool, isHovered: Bool) -> some View {
        let borderColor: Color = isActivePlaying
            ? Color.accentColor.opacity(0.38)
            : (isStarred
                ? Color.orange.opacity(0.42)
                : (isHovered ? Color.primary.opacity(0.16) : Color.primary.opacity(0.07)))
        let borderWidth: CGFloat = (isActivePlaying || isStarred) ? 1.15 : 0.85

        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(borderColor, lineWidth: borderWidth)
    }

    @ViewBuilder
    private func segmentContextMenu(seg: TranscriptSegment) -> some View {
        Button("复制本段") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(seg.text, forType: .string)
        }

        Button("播放本段") {
            if let audioPath = record.audioFilePath {
                playback.seek(to: seg.startTime, path: audioPath, autoPlay: true)
            }
        }
        .disabled(record.audioFilePath == nil)

        Button(seg.isStarred ? "取消标星" : "⭐ 标星本段") {
            viewModel.toggleSegmentStar(segmentID: seg.id)
        }

        Button("编辑本段文字") {
            startEditingSegment(seg)
        }

        Button("与下一段合并") {
            viewModel.mergeSegmentWithNext(segmentID: seg.id)
        }

        Divider()

        Button("删除本段", role: .destructive) {
            viewModel.deleteSegment(segmentID: seg.id)
        }
    }

    // MARK: - Speaker Rename Sheet

    private var speakerRenameSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("重命名说话人")
                .font(.headline)
            if let speakerID = editingSpeakerID {
                Text("原始标识：\(speakerID)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            TextField("输入真实姓名（如：张总）", text: $speakerAliasDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    saveSpeakerRename()
                }
            HStack {
                Spacer()
                Button("取消") { editingSpeakerID = nil }
                Button("保存") {
                    saveSpeakerRename()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    // MARK: - Helpers

    private func syncFromRecord(initial: Bool) {
        loadedRecordID = record.id
        editingTitle = record.title
        notesDraft = record.userNotes
        if initial {
            selectedRecordingPartIndex = nil
            selectedSpeakerFilter = nil
            onlyStarred = false
            transcriptFilterText = ""
            editingSegmentID = nil
            isAddingBookmark = false
            isNotesExpanded = !record.userNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !record.bookmarks.isEmpty
            if let audioPath = record.audioFilePath, !playback.isPlaying {
                playback.loadIfNeeded(path: audioPath)
            }
        }
    }

    private func commitTitleIfNeeded() {
        guard loadedRecordID == record.id else { return }
        let trimmed = editingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            editingTitle = record.title
            return
        }
        if trimmed != record.title {
            viewModel.updateMeetingTitle(trimmed)
        }
    }

    private func commitNotesIfNeeded() {
        guard loadedRecordID == record.id else { return }
        if notesDraft != record.userNotes {
            viewModel.updateUserNotes(notesDraft)
        }
    }

    private func submitNewBookmark() {
        let timestamp = parseTimestamp(newBookmarkTimeText)
        let label = newBookmarkLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.addBookmarkToSelectedMeeting(
            timestamp: timestamp,
            label: label.isEmpty ? "重点标记" : label
        )
        newBookmarkLabel = ""
        isAddingBookmark = false
    }

    private func parseTimestamp(_ raw: String) -> TimeInterval {
        let parts = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":")
            .compactMap { Double($0) }
        switch parts.count {
        case 1:
            return max(0, parts[0])
        case 2:
            return max(0, parts[0] * 60 + parts[1])
        case 3:
            return max(0, parts[0] * 3600 + parts[1] * 60 + parts[2])
        default:
            return playback.loadedFilePath == record.audioFilePath ? playback.currentTime : 0
        }
    }

    private func startEditingSegment(_ seg: TranscriptSegment) {
        editingSegmentID = seg.id
        editingSegmentText = seg.text
    }

    private func commitSegmentEdit(segmentID: UUID) {
        let trimmed = editingSegmentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            viewModel.updateSegmentText(segmentID: segmentID, newText: trimmed)
        }
        editingSegmentID = nil
    }

    private func saveSpeakerRename() {
        if let id = editingSpeakerID {
            viewModel.updateSpeakerAlias(speakerID: id, alias: speakerAliasDraft)
        }
        editingSpeakerID = nil
    }

    private func highlightedSegmentText(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return attributed }

        var searchRange = attributed.startIndex..<attributed.endIndex
        while let matchRange = attributed[searchRange].range(
            of: trimmed,
            options: [.caseInsensitive, .diacriticInsensitive]
        ) {
            attributed[matchRange].backgroundColor = .yellow.opacity(0.42)
            attributed[matchRange].foregroundColor = .primary
            guard matchRange.upperBound < attributed.endIndex else { break }
            searchRange = matchRange.upperBound..<attributed.endIndex
        }
        return attributed
    }
}
