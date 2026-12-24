import AppKit
import MeetingAgentCore
import SwiftUI

struct MinutesAgentPaneView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    let record: MeetingRecord

    enum MarkdownPreviewMode: String, CaseIterable, Identifiable {
        case formatted = "排版预览"
        case sourceEdit = "源码微调"

        var id: String { rawValue }
    }

    enum MinutesSectionFilter: String, CaseIterable, Identifiable {
        case all = "全部看板"
        case decisions = "核心决策"
        case actions = "行动待办"
        case topics = "议题与问题"

        var id: String { rawValue }
    }

    private struct KeyPointEditTarget: Equatable {
        let topicID: UUID
        let index: Int
    }

    // Dashboard & Filter State
    @State private var selectedSectionFilter: MinutesSectionFilter = .all
    @State private var selectedOwnerFilter: String? = nil
    @State private var isSummaryCopied: Bool = false

    // Structured Minutes Inline Editing State
    @State private var isEditingSummary: Bool = false
    @State private var summaryDraft: String = ""
    @State private var isAddingTag: Bool = false
    @State private var newTagDraft: String = ""

    @State private var hoveredDecisionID: UUID?
    @State private var editingDecisionID: UUID?
    @State private var editDecisionSummary: String = ""
    @State private var editDecisionRationale: String = ""
    @State private var newDecisionSummary: String = ""
    @State private var newDecisionRationale: String = ""

    @State private var hoveredActionItemID: UUID?
    @State private var editingActionItemID: UUID?
    @State private var editActionTitle: String = ""
    @State private var editActionOwner: String = ""
    @State private var editActionDue: String = ""

    @State private var newActionTitle: String = ""
    @State private var newActionOwner: String = "ME"
    @State private var newActionDue: String = ""

    // Topics Interactive State
    @State private var collapsedTopicIDs: Set<UUID> = []
    @State private var hoveredTopicID: UUID?
    @State private var editingTopicTitleID: UUID?
    @State private var editTopicTitleDraft: String = ""
    @State private var newTopicTitle: String = ""
    @State private var hoveredKeyPoint: KeyPointEditTarget?
    @State private var editingKeyPoint: KeyPointEditTarget?
    @State private var editKeyPointDraft: String = ""
    @State private var newKeyPointDrafts: [UUID: String] = [:]

    // Markdown Preview & Override State
    @State private var markdownMode: MarkdownPreviewMode = .formatted
    @State private var markdownSourceDraft: String = ""
    @State private var isMarkdownDraftDirty: Bool = false

    // Agent Chat Input Focus
    @FocusState private var isChatInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topInspectorBar
            Divider()

            switch viewModel.inspectorTab {
            case .minutes:
                structuredMinutesView
            case .markdown:
                markdownPreviewView
            case .agentChat:
                agentChatView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            resetTransientStateForRecord()
        }
        .onChange(of: record.id) { _, _ in
            resetTransientStateForRecord()
        }
        .onChange(of: record.minutes?.generatedAt) { _, _ in
            resetTransientStateForRecord()
        }
    }

    // MARK: - Top Tab & Action Bar

    private var topInspectorBar: some View {
        ViewThatFits(in: .horizontal) {
            // 1. 宽屏单行完整布局
            HStack(spacing: 10) {
                inspectorPicker(compact: false)
                    .frame(maxWidth: 360)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                if viewModel.isBusy {
                    cancelTaskButton
                }
                generateMinutesButton(compact: false)
                exportMarkdownButton(compact: false)
            }

            // 2. 中等宽度单行紧凑布局
            HStack(spacing: 6) {
                inspectorPicker(compact: true)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                if viewModel.isBusy {
                    cancelTaskButton
                }
                generateMinutesButton(compact: true)
                exportMarkdownButton(compact: true)
            }

            // 3. 窄屏双行自适应布局（360~480pt）
            VStack(spacing: 8) {
                inspectorPicker(compact: true)
                    .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if viewModel.isBusy {
                        cancelTaskButton
                    }
                    generateMinutesButton(compact: false)
                    exportMarkdownButton(compact: true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func inspectorPicker(compact: Bool) -> some View {
        Picker("", selection: $viewModel.inspectorTab) {
            ForEach(InspectorPaneTab.allCases) { tab in
                Text(compact ? compactTabTitle(for: tab) : tab.rawValue)
                    .lineLimit(1)
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func compactTabTitle(for tab: InspectorPaneTab) -> String {
        switch tab {
        case .minutes: return "结构化纪要"
        case .markdown: return "Markdown"
        case .agentChat: return "Agent 问答"
        }
    }

    private var cancelTaskButton: some View {
        Button("取消") {
            viewModel.cancelActiveTask()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
    }

    private func generateMinutesButton(compact: Bool) -> some View {
        Button {
            viewModel.triggerGenerateMinutes()
        } label: {
            Label(
                record.minutes == nil
                    ? "生成纪要"
                    : (compact ? "重新生成" : "重新生成"),
                systemImage: "sparkles"
            )
            .lineLimit(1)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(compact ? .small : .regular)
        .fixedSize()
        .disabled(viewModel.isBusy || record.segments.isEmpty)
        .help("使用大模型生成结构化纪要 (⌘G)")
    }

    private func exportMarkdownButton(compact: Bool) -> some View {
        Button {
            viewModel.exportMarkdownToDefaultDirectory(for: record)
        } label: {
            Label(compact ? "导出 .md" : "一键导出 .md", systemImage: "square.and.arrow.up")
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(compact ? .small : .regular)
        .fixedSize()
        .disabled(viewModel.isBusy)
        .help("导出 Markdown 到默认归档目录 (⌘E)")
    }

    // MARK: - Structured Minutes Tab

    private var isGeneratingMinutesInProgress: Bool {
        viewModel.isBusy && (
            !viewModel.streamingMinutesPreview.isEmpty
            || viewModel.statusMessage.contains("纪要")
            || viewModel.statusMessage.contains("历史会议")
            || viewModel.statusMessage.contains("分块")
        )
    }

    private var structuredMinutesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if isGeneratingMinutesInProgress {
                    streamingMinutesDashboard
                } else if let minutes = record.minutes {
                    let recordingParts = record.effectiveRecordingParts
                    minutesOverviewGrid(minutes)

                    if selectedSectionFilter == .all {
                        summaryCard(minutes)
                    }

                    if selectedSectionFilter == .all || selectedSectionFilter == .decisions {
                        decisionsCard(minutes)
                    }

                    if selectedSectionFilter == .all || selectedSectionFilter == .actions {
                        actionItemsCard(minutes)
                    }

                    if recordingParts.count >= 2 && (selectedSectionFilter == .all || selectedSectionFilter == .topics) {
                        recordingPartsTimelineCard(recordingParts)
                    }

                    if selectedSectionFilter == .all || selectedSectionFilter == .topics {
                        topicsCard(minutes)
                    }

                    if !record.toolProposals.isEmpty && (selectedSectionFilter == .all || selectedSectionFilter == .actions) {
                        proposalsCard
                    }
                } else {
                    ContentUnavailableView(
                        "尚未生成会议纪要",
                        systemImage: "sparkles",
                        description: Text("点击右上角「生成纪要」(⌘G)，由本地或 API 大模型自动提炼结论、决策与行动项，并生成标准 Markdown。")
                    )
                    .padding(.top, 40)

                    if !record.toolProposals.isEmpty {
                        proposalsCard
                    }
                }
            }
            .padding(14)
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var streamingMinutesDashboard: some View {
        let snapshot = MeetingPromptBuilder.inspectStreamingPreview(viewModel.streamingMinutesPreview)
        let stageSubtitle: String = {
            if snapshot.isThinking {
                return "模型正在深度推理分析逐字稿..."
            }
            if viewModel.streamingMinutesPreview.isEmpty {
                return viewModel.statusMessage.isEmpty ? "正在准备逐字稿与历史上下文..." : viewModel.statusMessage
            }
            return "正在结构化提炼核心决策、行动项与议题卡片..."
        }()

        return AxisSectionCard(
            title: "AI 正在提炼结构化看板",
            subtitle: stageSubtitle,
            icon: "sparkles",
            accent: .purple
        ) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                AxisBadgePill(
                    text: snapshot.isThinking ? "深度思考" : "结构化提取",
                    icon: snapshot.isThinking ? "brain.head.profile" : "bolt.fill",
                    color: .purple,
                    prominent: true
                )
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let suggestedTitle = snapshot.suggestedTitle, !suggestedTitle.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "text.badge.star")
                            .font(.caption)
                            .foregroundStyle(.purple)
                        Text("拟定主题：\(suggestedTitle)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous))
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 110), spacing: 8)],
                    spacing: 8
                ) {
                    streamingCountCard(
                        title: "核心决策",
                        count: snapshot.decisionsCount,
                        icon: "checkmark.seal.fill",
                        color: .green
                    )
                    streamingCountCard(
                        title: "行动项",
                        count: snapshot.actionItemsCount,
                        icon: "checklist",
                        color: .blue
                    )
                    streamingCountCard(
                        title: "议题卡片",
                        count: snapshot.topicsCount,
                        icon: "list.bullet.rectangle.portrait",
                        color: .indigo
                    )
                }

                if let partialSummary = snapshot.partialSummary, !partialSummary.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text("实时结论预览")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(partialSummary)
                            .font(.callout.weight(.medium))
                            .lineSpacing(3)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(11)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor).opacity(0.9))
                            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                                .fill(AxisTheme.subtleHeroGradient)
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.9)
                    )
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: snapshot.isThinking ? "sparkles" : "waveform.path.ecg")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(snapshot.isThinking ? "正在梳理逐字稿重点与决策逻辑，即将实时呈现结构化卡片..." : "正在解析核心结论与可执行待办...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color(nsColor: .textBackgroundColor).opacity(0.55),
                        in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                    )
                }

                DisclosureGroup("查看模型实时流输出") {
                    Group {
                        if viewModel.streamingMinutesPreview.isEmpty {
                            Text("等待模型返回首个流式片段...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        } else {
                            ScrollView {
                                Text(viewModel.streamingMinutesPreview)
                                    .font(.system(.caption, design: .monospaced))
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                            }
                            .frame(maxHeight: 160)
                        }
                    }
                    .background(
                        Color(nsColor: .textBackgroundColor).opacity(0.85),
                        in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.purple.opacity(0.16), lineWidth: 0.8)
                    )
                    .padding(.top, 6)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func streamingCountCard(title: String, count: Int, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(color.opacity(0.14))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(color)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("\(count)")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            color.opacity(0.06),
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                .strokeBorder(color.opacity(0.18), lineWidth: 0.85)
        )
    }

    private func minutesOverviewGrid(_ minutes: MeetingMinutes) -> some View {
        let totalCards = minutes.decisions.count + minutes.actionItems.count + minutes.topics.count
        let completedActions = minutes.actionItems.filter(\.isCompleted).count
        let openQuestionsCount = minutes.topics.reduce(0) { $0 + $1.openQuestions.count }
        let actionProgress = minutes.actionItems.isEmpty
            ? 0.0
            : Double(completedActions) / Double(minutes.actionItems.count)

        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 125), spacing: 8)],
            spacing: 8
        ) {
            kpiCard(
                filter: .all,
                title: "全部概览",
                metric: "\(totalCards) 张卡片",
                subtitle: "完整会议看板",
                icon: "square.grid.2x2.fill",
                accent: Color.accentColor,
                useBrandGradient: true,
                progress: nil
            )

            kpiCard(
                filter: .decisions,
                title: "核心决策",
                metric: "\(minutes.decisions.count) 项拍板",
                subtitle: minutes.decisions.isEmpty ? "待补充决策" : "已锁定结论",
                icon: "checkmark.seal.fill",
                accent: .green,
                useBrandGradient: false,
                progress: nil
            )

            kpiCard(
                filter: .actions,
                title: "行动待办",
                metric: "\(completedActions)/\(minutes.actionItems.count) 已完成",
                subtitle: minutes.actionItems.isEmpty ? "暂无待办" : "完成率 \(Int((actionProgress * 100).rounded()))%",
                icon: "checklist",
                accent: .blue,
                useBrandGradient: false,
                progress: minutes.actionItems.isEmpty ? nil : actionProgress
            )

            kpiCard(
                filter: .topics,
                title: "议题与待确认",
                metric: "\(minutes.topics.count) 议题 · \(openQuestionsCount) 待确认",
                subtitle: openQuestionsCount > 0 ? "含待跟进问题" : "议题结构拆解",
                icon: "list.bullet.rectangle.portrait",
                accent: openQuestionsCount > 0 ? .orange : .indigo,
                useBrandGradient: false,
                progress: nil
            )
        }
    }

    private func kpiCard(
        filter: MinutesSectionFilter,
        title: String,
        metric: String,
        subtitle: String,
        icon: String,
        accent: Color,
        useBrandGradient: Bool,
        progress: Double?
    ) -> some View {
        let isSelected = selectedSectionFilter == filter

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                if filter == .all {
                    selectedSectionFilter = .all
                } else {
                    selectedSectionFilter = (selectedSectionFilter == filter) ? .all : filter
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(useBrandGradient ? AnyShapeStyle(AxisTheme.brandGradient) : AnyShapeStyle(accent.opacity(0.16)))
                            .frame(width: 24, height: 24)
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(useBrandGradient ? Color.white : accent)
                    }

                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if isSelected {
                        Circle()
                            .fill(accent)
                            .frame(width: 6, height: 6)
                    }
                }

                Text(metric)
                    .font(.system(.callout, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if let progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(accent.opacity(0.15))
                            Capsule()
                                .fill(accent)
                                .frame(width: max(0, geo.size.width * min(1, max(0, progress))))
                        }
                    }
                    .frame(height: 5)
                } else {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? accent.opacity(0.08)
                            : Color(nsColor: .controlBackgroundColor)
                    )
                    .shadow(color: (isSelected ? accent : .black).opacity(isSelected ? 0.08 : 0.03), radius: 5, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected ? accent.opacity(0.55) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 1.4 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .help(filter == .all ? "显示全部看板模块" : "点击聚焦「\(title)」，再次点击恢复全部")
    }

    private func summaryCard(_ minutes: MeetingMinutes) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    summaryCardHeaderTitle
                    Spacer(minLength: 6)
                    summaryCardHeaderActions(minutes, compact: false)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        summaryCardHeaderTitle
                        Spacer(minLength: 4)
                        if !minutes.modelUsed.isEmpty {
                            AxisBadgePill(
                                text: minutes.modelUsed,
                                icon: "cpu",
                                color: .purple
                            )
                        }
                    }
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        summaryCardActionButtons(minutes, compact: true)
                    }
                }
            }

            if isEditingSummary {
                TextField("输入会议核心结论...", text: $summaryDraft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                    .onSubmit {
                        saveSummaryEdit()
                    }

                HStack(spacing: 6) {
                    Spacer()
                    Button("取消") {
                        isEditingSummary = false
                    }
                    .controlSize(.small)

                    Button("保存") {
                        saveSummaryEdit()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else {
                Text(minutes.oneLineSummary.isEmpty ? "（点击右上角铅笔补充一句话结论）" : minutes.oneLineSummary)
                    .font(.body.weight(.medium))
                    .lineSpacing(3.5)
                    .foregroundStyle(minutes.oneLineSummary.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        summaryDraft = minutes.oneLineSummary
                        isEditingSummary = true
                    }
            }

            Divider()
                .opacity(0.45)

            // 可视化交互标签芯片栏
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "tag.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(minutes.tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Button {
                                    viewModel.removeMinutesTag(tag)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 14, height: 14)
                                        .background(Color.primary.opacity(0.06), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .help("移除标签 #\(tag)")
                            }
                            .padding(.leading, 8)
                            .padding(.trailing, 5)
                            .padding(.vertical, 3.5)
                            .background(Color(nsColor: .textBackgroundColor).opacity(0.8), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.75)
                            )
                        }

                        if isAddingTag {
                            HStack(spacing: 4) {
                                Text("#")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.accentColor)
                                TextField("输入标签", text: $newTagDraft)
                                    .textFieldStyle(.plain)
                                    .font(.caption)
                                    .frame(width: 72)
                                    .onSubmit {
                                        submitNewTag()
                                    }
                                Button {
                                    isAddingTag = false
                                    newTagDraft = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color(nsColor: .textBackgroundColor), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.9)
                            )
                        } else {
                            Button {
                                newTagDraft = ""
                                isAddingTag = true
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 9.5, weight: .bold))
                                    Text("标签")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Color.accentColor.opacity(0.09), in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            Color.accentColor.opacity(0.28),
                                            style: StrokeStyle(lineWidth: 0.8, dash: [3, 2])
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                            .help("新增会议标签")
                        }
                    }
                    .padding(.vertical, 1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            if !minutes.relatedMeetingTitles.isEmpty {
                HStack(alignment: .center, spacing: 6) {
                    Label("关联历史会议", systemImage: "link")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(minutes.relatedMeetingTitles, id: \.self) { relatedTitle in
                                let matched = viewModel.meetings.first {
                                    $0.id != record.id && $0.title == relatedTitle
                                } ?? viewModel.meetings.first {
                                    $0.id != record.id && $0.title.localizedCaseInsensitiveContains(relatedTitle)
                                }

                                Button {
                                    if let matched {
                                        viewModel.selectedMeetingID = matched.id
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.text")
                                            .font(.system(size: 9.5))
                                        Text(relatedTitle)
                                            .font(.caption2.weight(.medium))
                                            .lineLimit(1)
                                        if matched != nil {
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 8.5, weight: .bold))
                                        }
                                    }
                                    .foregroundStyle(matched != nil ? Color.accentColor : .secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        matched != nil ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.05),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(
                                                matched != nil ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.10),
                                                lineWidth: 0.75
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(matched == nil)
                                .help(matched != nil ? "跳转到关联会议《\(relatedTitle)》" : "当前列表中暂无同名会议记录")
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                    .fill(AxisTheme.subtleHeroGradient)
            }
            .shadow(color: Color.accentColor.opacity(0.06), radius: 8, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 1)
        )
    }

    private var summaryCardHeaderTitle: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(AxisTheme.brandGradient)
                    .frame(width: 26, height: 26)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("一句话结论")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private func summaryCardHeaderActions(_ minutes: MeetingMinutes, compact: Bool) -> some View {
        HStack(spacing: 6) {
            if !minutes.modelUsed.isEmpty {
                AxisBadgePill(
                    text: minutes.modelUsed,
                    icon: "cpu",
                    color: .purple
                )
            }
            summaryCardActionButtons(minutes, compact: compact)
        }
    }

    @ViewBuilder
    private func summaryCardActionButtons(_ minutes: MeetingMinutes, compact: Bool) -> some View {
        Menu {
            ForEach(MarkdownTemplateStyle.allCases) { style in
                Button {
                    viewModel.setMarkdownTemplate(style)
                    viewModel.triggerGenerateMinutes()
                } label: {
                    HStack {
                        Text(style.displayName)
                        if viewModel.settings.markdownTemplate == style {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(compact ? "换风格" : "切换风格重生成")
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.055), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(viewModel.isBusy || record.segments.isEmpty)
        .help("切换纪要模板风格并立即重新生成")

        Button {
            copySummaryToClipboard(minutes.oneLineSummary)
        } label: {
            Image(systemName: isSummaryCopied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isSummaryCopied ? Color.green : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    isSummaryCopied ? Color.green.opacity(0.14) : Color.primary.opacity(0.05),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .disabled(minutes.oneLineSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .help("复制核心结论")

        Button {
            if isEditingSummary {
                isEditingSummary = false
            } else {
                summaryDraft = minutes.oneLineSummary
                isEditingSummary = true
            }
        } label: {
            Image(systemName: "pencil")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isEditingSummary ? Color.accentColor : .secondary)
                .frame(width: 24, height: 24)
                .background(
                    isEditingSummary ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                    in: Circle()
                )
        }
        .buttonStyle(.plain)
        .help("原地编辑一句话结论")
    }

    private func decisionsCard(_ minutes: MeetingMinutes) -> some View {
        AxisSectionCard(
            title: "核心决策",
            icon: "checkmark.seal.fill",
            accent: .green,
            countBadge: minutes.decisions.count
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if minutes.decisions.isEmpty {
                    Text("暂无核心决策记录，可在下方直接补充。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(minutes.decisions) { decision in
                        decisionRow(decision)
                    }
                }

                Divider()
                    .padding(.vertical, 2)

                // + 添加决策输入行（窄屏自动折为两行紧凑布局）
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("添加新决策结论...", text: $newDecisionSummary)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(minWidth: 180)
                            .onSubmit { submitNewDecision() }
                        TextField("决策依据（可选）", text: $newDecisionRationale)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 150)
                            .fixedSize(horizontal: true, vertical: false)
                            .onSubmit { submitNewDecision() }
                        Button("添加决策") {
                            submitNewDecision()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(newDecisionSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("添加新决策结论...", text: $newDecisionSummary)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .onSubmit { submitNewDecision() }
                        }
                        HStack(spacing: 6) {
                            TextField("决策依据（可选）", text: $newDecisionRationale)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .onSubmit { submitNewDecision() }
                            Button("添加决策") {
                                submitNewDecision()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(newDecisionSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func decisionRow(_ decision: DecisionItem) -> some View {
        let isEditing = editingDecisionID == decision.id
        let isHovered = hoveredDecisionID == decision.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    Circle()
                        .fill(Color.green.opacity(0.14))
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.green)
                }
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 5) {
                    Text(decision.summary)
                        .font(.body)
                        .lineSpacing(2)
                        .textSelection(.enabled)

                    if let rationale = decision.rationale, !rationale.isEmpty {
                        HStack(alignment: .top, spacing: 7) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(Color.green.opacity(0.55))
                                .frame(width: 2.5)
                            Text("依据：\(rationale)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color.green.opacity(0.055),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    beginEditingDecision(decision)
                }
                .help("点击原地编辑决策内容与依据")

                HStack(spacing: 5) {
                    if isHovered || isEditing {
                        Button {
                            viewModel.promoteDecisionToActionItem(decision)
                        } label: {
                            Label("转为待办", systemImage: "arrow.right.circle")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.blue.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("将该条决策一键转为行动待办")

                        Button {
                            if isEditing {
                                editingDecisionID = nil
                            } else {
                                beginEditingDecision(decision)
                            }
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundStyle(isEditing ? Color.accentColor : .secondary)
                                .frame(width: 22, height: 22)
                                .background(
                                    isEditing ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                        .help("修改该条决策")

                        Button {
                            if editingDecisionID == decision.id {
                                editingDecisionID = nil
                            }
                            viewModel.deleteDecision(decisionID: decision.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.red.opacity(0.85))
                                .frame(width: 22, height: 22)
                                .background(Color.red.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("删除该条决策")
                    }
                }
            }

            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("决策结论", text: $editDecisionSummary, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .lineLimit(1...4)
                        .onSubmit { commitDecisionEdit(decision) }

                    TextField("决策依据（可选）", text: $editDecisionRationale, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .lineLimit(1...3)
                        .onSubmit { commitDecisionEdit(decision) }

                    HStack(spacing: 6) {
                        Spacer()
                        Button("取消") {
                            editingDecisionID = nil
                        }
                        .controlSize(.mini)

                        Button("保存") {
                            commitDecisionEdit(decision)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(editDecisionSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(9)
                .background(
                    Color(nsColor: .textBackgroundColor).opacity(0.8),
                    in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(Color.green.opacity(0.28), lineWidth: 0.85)
                )
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 7)
        .background(
            (isHovered || isEditing) ? Color.primary.opacity(0.04) : Color.clear,
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .onHover { hovering in
            if hovering {
                hoveredDecisionID = decision.id
            } else if hoveredDecisionID == decision.id {
                hoveredDecisionID = nil
            }
        }
    }

    private func actionItemsCard(_ minutes: MeetingMinutes) -> some View {
        let totalCount = minutes.actionItems.count
        let completedCount = minutes.actionItems.filter(\.isCompleted).count
        let completionRatio = totalCount > 0 ? Double(completedCount) / Double(totalCount) : 0
        let completionPercent = Int((completionRatio * 100).rounded())
        let ownerNames = uniqueResolvedOwners(from: minutes.actionItems)
        let activeOwnerFilter = ownerNames.contains(selectedOwnerFilter ?? "") ? selectedOwnerFilter : nil
        let displayedItems = minutes.actionItems.filter { item in
            guard let activeOwnerFilter else { return true }
            return record.resolvedSpeakerName(for: item.owner) == activeOwnerFilter
        }

        return AxisSectionCard(
            title: "行动项 Action Items",
            icon: "checklist",
            accent: .blue,
            countBadge: minutes.actionItems.count
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if minutes.actionItems.isEmpty {
                    Text("暂无行动项，可在下方新增待办事项与负责人。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    // 可视化完成度进度条 + 负责人筛选胶囊栏
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.blue.opacity(0.12))
                                    Capsule()
                                        .fill(completedCount == totalCount ? Color.green : Color.blue)
                                        .frame(width: max(0, geo.size.width * min(1, max(0, completionRatio))))
                                }
                            }
                            .frame(height: 6)

                            Text("\(completedCount)/\(totalCount) · \(completionPercent)%")
                                .font(.system(.caption2, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(completedCount == totalCount ? .green : .secondary)
                                .fixedSize()
                        }

                        if !ownerNames.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ownerFilterCapsule(title: "全部", isSelected: activeOwnerFilter == nil) {
                                        selectedOwnerFilter = nil
                                    }

                                    ForEach(ownerNames, id: \.self) { owner in
                                        ownerFilterCapsule(
                                            title: "@\(owner)",
                                            isSelected: activeOwnerFilter == owner
                                        ) {
                                            selectedOwnerFilter = (activeOwnerFilter == owner) ? nil : owner
                                        }
                                    }
                                }
                                .padding(.vertical, 1)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(9)
                    .background(
                        Color.blue.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                            .strokeBorder(Color.blue.opacity(0.14), lineWidth: 0.75)
                    )

                    if displayedItems.isEmpty {
                        HStack(spacing: 8) {
                            Text("当前负责人筛选下暂无待办项")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("显示全部") {
                                selectedOwnerFilter = nil
                            }
                            .controlSize(.mini)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(displayedItems) { item in
                            actionItemRow(item)
                        }
                    }
                }

                Divider()
                    .padding(.vertical, 2)

                // + 新增行动项快捷输入行（窄屏自动折为两行紧凑布局）
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("新增行动项内容...", text: $newActionTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(minWidth: 160)
                            .onSubmit { submitNewActionItem() }
                        TextField("负责人", text: $newActionOwner)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 82)
                            .fixedSize(horizontal: true, vertical: false)
                            .onSubmit { submitNewActionItem() }
                        TextField("截止日期", text: $newActionDue)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .frame(width: 96)
                            .fixedSize(horizontal: true, vertical: false)
                            .onSubmit { submitNewActionItem() }
                        Button("+ 新增行动项") {
                            submitNewActionItem()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(newActionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("新增行动项内容...", text: $newActionTitle)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .onSubmit { submitNewActionItem() }
                        }
                        HStack(spacing: 6) {
                            TextField("负责人", text: $newActionOwner)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .frame(minWidth: 64, maxWidth: 100)
                                .onSubmit { submitNewActionItem() }
                            TextField("截止日期", text: $newActionDue)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                .frame(minWidth: 72, maxWidth: 120)
                                .onSubmit { submitNewActionItem() }
                            Spacer(minLength: 0)
                            Button("+ 新增行动项") {
                                submitNewActionItem()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(newActionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func ownerFilterCapsule(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(isSelected ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    isSelected ? Color.blue : Color(nsColor: .textBackgroundColor).opacity(0.85),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? Color.blue : Color.primary.opacity(0.12),
                            lineWidth: 0.75
                        )
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func actionItemRow(_ item: ActionItem) -> some View {
        let isEditing = editingActionItemID == item.id
        let isHovered = hoveredActionItemID == item.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                Button {
                    viewModel.toggleActionItemCompletion(item.id)
                } label: {
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(item.isCompleted ? .green : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .padding(.top, 1.5)

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.body)
                        .lineSpacing(2)
                        .strikethrough(item.isCompleted)
                        .foregroundStyle(item.isCompleted ? .secondary : .primary)

                    HStack(spacing: 6) {
                        AxisBadgePill(
                            text: "@\(record.resolvedSpeakerName(for: item.owner))",
                            icon: "person.fill",
                            color: item.isCompleted ? .secondary : .blue,
                            prominent: !item.isCompleted
                        )
                        if let due = item.dueDateText, !due.isEmpty {
                            AxisBadgePill(
                                text: due,
                                icon: "calendar",
                                color: item.isCompleted ? .secondary : .orange
                            )
                        }
                    }
                }
                .opacity(item.isCompleted ? 0.65 : 1.0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    beginEditingActionItem(item)
                }
                .help("点击展开原地编辑该行动项")

                HStack(spacing: 5) {
                    if item.exportedToReminders {
                        AxisBadgePill(
                            text: "已入提醒",
                            icon: "bell.fill",
                            color: .green,
                            prominent: true
                        )
                    } else {
                        Button {
                            Task { await viewModel.syncSingleActionItemToReminders(item) }
                        } label: {
                            Label("提醒", systemImage: "bell.badge")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 3)
                                .background(Color.blue.opacity(0.09), in: Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.blue.opacity(0.22), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("一键写入 macOS 系统「提醒事项」")
                    }

                    if isHovered || isEditing {
                        Button {
                            if isEditing {
                                editingActionItemID = nil
                            } else {
                                beginEditingActionItem(item)
                            }
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundStyle(isEditing ? Color.accentColor : .secondary)
                                .frame(width: 22, height: 22)
                                .background(
                                    isEditing ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                        .help("修改行动项内容、负责人或截止日期")

                        Button {
                            if editingActionItemID == item.id {
                                editingActionItemID = nil
                            }
                            viewModel.deleteActionItem(itemID: item.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.red.opacity(0.85))
                                .frame(width: 22, height: 22)
                                .background(Color.red.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("删除该行动项")
                    }
                }
            }

            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("事项标题", text: $editActionTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .onSubmit { commitActionItemEdit(original: item) }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            HStack(spacing: 4) {
                                Text("负责人:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("负责人", text: $editActionOwner)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                    .frame(width: 100)
                            }
                            .fixedSize()

                            HStack(spacing: 4) {
                                Text("截止:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                TextField("如 周五前 / 2026-12-05", text: $editActionDue)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                    .frame(width: 140)
                            }
                            .fixedSize()

                            Spacer(minLength: 4)

                            Button("取消") {
                                editingActionItemID = nil
                            }
                            .controlSize(.mini)
                            .fixedSize()

                            Button("保存") {
                                commitActionItemEdit(original: item)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .fixedSize()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    Text("负责人:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("负责人", text: $editActionOwner)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.caption)
                                        .frame(minWidth: 64, maxWidth: 100)
                                }
                                HStack(spacing: 4) {
                                    Text("截止:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("截止日期", text: $editActionDue)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.caption)
                                        .frame(minWidth: 80, maxWidth: 140)
                                }
                            }
                            HStack(spacing: 6) {
                                Spacer()
                                Button("取消") {
                                    editingActionItemID = nil
                                }
                                .controlSize(.mini)
                                Button("保存") {
                                    commitActionItemEdit(original: item)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .padding(9)
                .background(
                    Color(nsColor: .textBackgroundColor).opacity(0.8),
                    in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.85)
                )
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 7)
        .background(
            (isHovered || isEditing) ? Color.primary.opacity(0.04) : Color.clear,
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .onHover { hovering in
            if hovering {
                hoveredActionItemID = item.id
            } else if hoveredActionItemID == item.id {
                hoveredActionItemID = nil
            }
        }
    }

    private func recordingPartsTimelineCard(_ parts: [RecordingSegmentPart]) -> some View {
        AxisSectionCard(
            title: "多录音分段纪要时间轴",
            subtitle: "长会议按 15 分钟 / 3800 字自动分段提炼",
            icon: "rectangle.split.3x1",
            accent: .teal,
            countBadge: parts.count
        ) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(parts) { part in
                    recordingPartTimelineRow(part)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recordingPartTimelineRow(_ part: RecordingSegmentPart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            ZStack {
                                Circle()
                                    .fill(Color.teal.opacity(0.16))
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.teal.opacity(0.32), lineWidth: 0.75)
                                    )
                                Text("\(part.index)")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.teal)
                            }
                            Text("分段 \(part.index)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.teal)
                                .lineLimit(1)
                        }
                        .fixedSize()

                        AxisBadgePill(
                            text: part.formattedTimeRange,
                            icon: "clock",
                            color: .secondary
                        )

                        AxisBadgePill(
                            text: "\(part.characterCount) 字",
                            icon: "text.alignleft",
                            color: .blue
                        )

                        if part.audioFilePath != nil {
                            AxisBadgePill(
                                text: "已切片 WAV",
                                icon: "waveform",
                                color: .teal,
                                prominent: true
                            )
                        }
                    }
                    .padding(.vertical, 1)
                }
                .fixedSize(horizontal: false, vertical: true)

                if let audioPath = record.audioFilePath {
                    Button {
                        viewModel.playback.seek(to: part.startTime, path: audioPath, autoPlay: true)
                    } label: {
                        Label("跳播该段", systemImage: "play.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.teal.opacity(0.28), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("从 \(part.formattedTimeRange) 起点开始播放")
                }
            }

            if let summary = part.segmentSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
               !summary.isEmpty {
                Text(summary)
                    .font(.callout)
                    .lineSpacing(2.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("点击右上角「重新生成」，将按此录音分段逐段提炼阶段摘要后汇总全局纪要")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.65),
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                .strokeBorder(Color.teal.opacity(0.18), lineWidth: 0.85)
        )
    }

    private func topicsCard(_ minutes: MeetingMinutes) -> some View {
        AxisSectionCard(
            title: "议题与待确认看板",
            icon: "list.bullet.rectangle.portrait",
            accent: .indigo,
            countBadge: minutes.topics.count
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if minutes.topics.isEmpty {
                    Text("暂无议题卡片，可在下方直接新增讨论议题。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(minutes.topics.enumerated()), id: \.element.id) { idx, topic in
                        topicSubCard(index: idx, topic: topic)
                    }
                }

                Divider()
                    .padding(.vertical, 2)

                HStack(spacing: 6) {
                    Image(systemName: "plus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("新增议题卡片标题...", text: $newTopicTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                        .onSubmit { submitNewTopicSection() }
                    Button("+ 新增议题卡片") {
                        submitNewTopicSection()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(newTopicTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func topicSubCard(index: Int, topic: TopicSection) -> some View {
        let isCollapsed = collapsedTopicIDs.contains(topic.id)
        let isEditingTitle = editingTopicTitleID == topic.id
        let isHovered = hoveredTopicID == topic.id

        return VStack(alignment: .leading, spacing: 8) {
            // 议题标题栏（支持点击折叠/展开、改标题、删除）
            HStack(alignment: .center, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isCollapsed {
                            collapsedTopicIDs.remove(topic.id)
                        } else {
                            collapsedTopicIDs.insert(topic.id)
                        }
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)

                ZStack {
                    Circle()
                        .fill(Color.indigo.opacity(0.14))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.indigo.opacity(0.28), lineWidth: 0.75)
                        )
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.indigo)
                }

                if isEditingTitle {
                    TextField("议题标题", text: $editTopicTitleDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline.weight(.semibold))
                        .onSubmit { commitTopicTitleEdit(topic) }

                    Button("保存") {
                        commitTopicTitleEdit(topic)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .fixedSize()

                    Button("取消") {
                        editingTopicTitleID = nil
                    }
                    .controlSize(.mini)
                    .fixedSize()
                } else {
                    HStack(spacing: 6) {
                        Text(topic.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        Spacer(minLength: 4)

                        if !topic.keyPoints.isEmpty {
                            AxisBadgePill(
                                text: "\(topic.keyPoints.count) 要点",
                                color: .indigo
                            )
                        }
                        if !topic.openQuestions.isEmpty {
                            AxisBadgePill(
                                text: "\(topic.openQuestions.count) 待确认",
                                icon: "questionmark.circle.fill",
                                color: .orange,
                                prominent: true
                            )
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if isCollapsed {
                                collapsedTopicIDs.remove(topic.id)
                            } else {
                                collapsedTopicIDs.insert(topic.id)
                            }
                        }
                    }

                    if isHovered {
                        Button {
                            editingTopicTitleID = topic.id
                            editTopicTitleDraft = topic.title
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 22)
                                .background(Color.primary.opacity(0.05), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("修改议题标题")

                        Button {
                            deleteTopic(topic.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.red.opacity(0.85))
                                .frame(width: 22, height: 22)
                                .background(Color.red.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("删除该议题卡片")
                    }
                }
            }

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(topic.keyPoints.enumerated()), id: \.offset) { pIdx, point in
                        topicKeyPointRow(topicID: topic.id, index: pIdx, point: point)
                    }

                    // 轻量 + 补充要点输入框
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle")
                            .font(.caption2)
                            .foregroundStyle(.indigo.opacity(0.75))
                        TextField("补充要点...", text: keyPointDraftBinding(for: topic.id))
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .onSubmit { submitNewKeyPoint(for: topic.id) }
                        Button("添加") {
                            submitNewKeyPoint(for: topic.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .fixedSize()
                        .disabled((newKeyPointDrafts[topic.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.leading, 22)
                    .padding(.top, 2)

                    ForEach(Array(topic.openQuestions.enumerated()), id: \.offset) { qIdx, question in
                        openQuestionRow(topicID: topic.id, questionIndex: qIdx, question: question)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.65),
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                .strokeBorder(Color.indigo.opacity(0.16), lineWidth: 0.85)
        )
        .onHover { hovering in
            if hovering {
                hoveredTopicID = topic.id
            } else if hoveredTopicID == topic.id {
                hoveredTopicID = nil
            }
        }
    }

    private func topicKeyPointRow(topicID: UUID, index: Int, point: String) -> some View {
        let target = KeyPointEditTarget(topicID: topicID, index: index)
        let isEditing = editingKeyPoint == target
        let isHovered = hoveredKeyPoint == target

        return Group {
            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("编辑讨论要点", text: $editKeyPointDraft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout)
                        .lineLimit(1...4)
                        .onSubmit { commitKeyPointEdit(topicID: topicID, index: index) }
                    HStack(spacing: 6) {
                        Spacer()
                        Button("取消") {
                            editingKeyPoint = nil
                        }
                        .controlSize(.mini)
                        Button("保存") {
                            commitKeyPointEdit(topicID: topicID, index: index)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(editKeyPointDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(8)
                .background(
                    Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .padding(.leading, 22)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Circle()
                        .fill(Color.indigo.opacity(0.5))
                        .frame(width: 4.5, height: 4.5)
                        .offset(y: -2)
                    Text(point)
                        .font(.body)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            editingKeyPoint = target
                            editKeyPointDraft = point
                        }

                    if isHovered {
                        Button {
                            editingKeyPoint = target
                            editKeyPointDraft = point
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .background(Color.primary.opacity(0.05), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("编辑要点")

                        Button {
                            if editingKeyPoint == target {
                                editingKeyPoint = nil
                            }
                            if hoveredKeyPoint == target {
                                hoveredKeyPoint = nil
                            }
                            viewModel.deleteTopicKeyPoint(topicID: topicID, pointIndex: index)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                                .foregroundStyle(.red.opacity(0.85))
                                .frame(width: 20, height: 20)
                                .background(Color.red.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("删除要点")
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 6)
                .background(
                    isHovered ? Color.primary.opacity(0.04) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .padding(.leading, 16)
                .onHover { hovering in
                    if hovering {
                        hoveredKeyPoint = target
                    } else if hoveredKeyPoint == target {
                        hoveredKeyPoint = nil
                    }
                }
            }
        }
    }

    private func openQuestionRow(topicID: UUID, questionIndex: Int, question: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                openQuestionLabel(question)
                Spacer(minLength: 4)
                openQuestionButtons(topicID: topicID, questionIndex: questionIndex)
            }

            VStack(alignment: .leading, spacing: 6) {
                openQuestionLabel(question)
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    openQuestionButtons(topicID: topicID, questionIndex: questionIndex)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.09),
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
        )
        .padding(.leading, 22)
    }

    private func openQuestionLabel(_ question: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "questionmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.top, 2)
            Text("待确认：\(question)")
                .font(.callout)
                .foregroundStyle(Color.orange)
                .textSelection(.enabled)
        }
    }

    private func openQuestionButtons(topicID: UUID, questionIndex: Int) -> some View {
        HStack(spacing: 6) {
            Button {
                viewModel.convertOpenQuestionToActionItem(
                    topicID: topicID,
                    questionIndex: questionIndex,
                    owner: "ME"
                )
            } label: {
                Label("转为待办", systemImage: "arrow.right.circle")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(Color.blue.opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("转为行动待办并分配给 ME")

            Button {
                viewModel.dismissOpenQuestion(topicID: topicID, questionIndex: questionIndex)
            } label: {
                Label("已解决", systemImage: "checkmark.circle")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .background(Color.green.opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("标记为已解决并从待确认列表移除")
        }
    }

    private var proposalsCard: some View {
        let pendingCount = record.toolProposals.filter { $0.status == .pending }.count
        return AxisSectionCard(
            title: "Agent 行动提案",
            subtitle: "需确认后写入系统",
            icon: "wand.and.stars",
            accent: .purple,
            countBadge: pendingCount > 0 ? pendingCount : record.toolProposals.count
        ) {
            if pendingCount > 0 {
                Button {
                    Task { await viewModel.approveAllPendingProposals() }
                } label: {
                    Label("一键全部批准 (\(pendingCount))", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(record.toolProposals) { proposal in
                    proposalRow(proposal)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func proposalRow(_ proposal: AgentToolProposal) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.blue.opacity(0.12))
                    .frame(width: 28, height: 28)
                Image(systemName: iconName(for: proposal.kind))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.blue)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(proposal.title)
                    .font(.callout.weight(.medium))
                if let result = proposal.resultMessage {
                    Text(result)
                        .font(.caption)
                        .foregroundStyle(proposal.status == .approved ? .green : .red)
                } else if let due = proposal.dueDateISO, !due.isEmpty {
                    Text("时间：\(due)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            switch proposal.status {
            case .pending:
                Button("批准写入") {
                    Task { await viewModel.approveProposal(proposal) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("忽略") {
                    viewModel.rejectProposal(proposal)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            case .approved:
                AxisBadgePill(text: "已执行", icon: "checkmark.circle.fill", color: .green, prominent: true)
            case .rejected:
                AxisBadgePill(text: "已忽略", color: .secondary)
            case .failed:
                Button("重试") {
                    Task { await viewModel.approveProposal(proposal) }
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.7),
            in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
    }

    private func iconName(for kind: AgentToolProposalKind) -> String {
        switch kind {
        case .createReminder: return "checklist"
        case .createCalendarEvent: return "calendar.badge.plus"
        case .exportMarkdown: return "doc.text"
        }
    }

    // MARK: - Markdown Preview & Source Override Tab

    private var markdownPreviewView: some View {
        let rendered = viewModel.renderPreviewMarkdown(for: record)
        let templateBinding = Binding<MarkdownTemplateStyle>(
            get: { viewModel.settings.markdownTemplate },
            set: { newStyle in
                viewModel.setMarkdownTemplate(newStyle)
            }
        )

        return VStack(spacing: 0) {
            // 顶栏：模板下拉框 + 排版/源码双模切换 + 导出动作（窄屏自适应）
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Picker("模板", selection: templateBinding) {
                        ForEach(MarkdownTemplateStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 175)
                    .fixedSize()
                    .help("切换 Markdown 导出模板（即刻刷新预览）")

                    Picker("", selection: $markdownMode) {
                        ForEach(MarkdownPreviewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                    .fixedSize()

                    if record.customMarkdownOverride != nil {
                        customOverrideBadge
                    }

                    Spacer(minLength: 6)

                    Button("复制 MD") {
                        viewModel.copyMarkdownToClipboard()
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Button("用默认应用打开") {
                        viewModel.openExportedMarkdownInDefaultApp(for: record)
                    }
                    .controlSize(.small)
                    .fixedSize()

                    Button("保存到默认目录") {
                        viewModel.exportMarkdownToDefaultDirectory(for: record)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize()
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Picker("模板", selection: templateBinding) {
                            ForEach(MarkdownTemplateStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(minWidth: 110, maxWidth: 175)
                        .help("切换 Markdown 导出模板（即刻刷新预览）")

                        Spacer(minLength: 4)

                        Picker("", selection: $markdownMode) {
                            ForEach(MarkdownPreviewMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 138)
                        .fixedSize()
                    }

                    HStack(spacing: 6) {
                        if record.customMarkdownOverride != nil {
                            customOverrideBadge
                        }
                        Spacer(minLength: 0)

                        Button {
                            viewModel.copyMarkdownToClipboard()
                        } label: {
                            Label("复制 MD", systemImage: "doc.on.doc")
                        }
                        .controlSize(.small)
                        .fixedSize()

                        Button {
                            viewModel.openExportedMarkdownInDefaultApp(for: record)
                        } label: {
                            Label("打开", systemImage: "arrow.up.forward.app")
                        }
                        .controlSize(.small)
                        .fixedSize()
                        .help("用默认应用打开")

                        Button {
                            viewModel.exportMarkdownToDefaultDirectory(for: record)
                        } label: {
                            Label("导出 .md", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .fixedSize()
                        .help("保存到默认目录")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            switch markdownMode {
            case .formatted:
                FormattedMarkdownDocumentView(markdown: rendered)
            case .sourceEdit:
                markdownSourceEditor(rendered: rendered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if !isMarkdownDraftDirty {
                markdownSourceDraft = rendered
            }
        }
        .onChange(of: rendered) { _, updated in
            if !isMarkdownDraftDirty {
                markdownSourceDraft = updated
            }
        }
    }

    private var customOverrideBadge: some View {
        Text("已自定义")
            .font(.caption2.bold())
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.14), in: Capsule())
            .help("当前使用源码微调后的自定义 Markdown")
    }

    private func markdownSourceEditor(rendered: String) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    sourceEditorHintLabel
                    Spacer(minLength: 6)
                    sourceEditorButtons(rendered: rendered)
                }

                VStack(alignment: .leading, spacing: 6) {
                    sourceEditorHintLabel
                    HStack(spacing: 8) {
                        Spacer()
                        sourceEditorButtons(rendered: rendered)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            TextEditor(text: Binding(
                get: { markdownSourceDraft },
                set: { newVal in
                    markdownSourceDraft = newVal
                    isMarkdownDraftDirty = (newVal != rendered)
                }
            ))
            .font(.system(.body, design: .monospaced))
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var sourceEditorHintLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(
                record.customMarkdownOverride != nil
                    ? "当前处于手动微调覆盖模式，导出与复制将以保存后的源码为准。"
                    : "可直接微调 Markdown 源码，点击「保存自定义修改」锁定当前内容。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func sourceEditorButtons(rendered: String) -> some View {
        Button("重置为自动生成") {
            viewModel.updateCustomMarkdownOverride(nil)
            isMarkdownDraftDirty = false
            DispatchQueue.main.async {
                if let latest = viewModel.selectedMeeting {
                    markdownSourceDraft = viewModel.renderPreviewMarkdown(for: latest)
                }
            }
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(record.customMarkdownOverride == nil && !isMarkdownDraftDirty)

        Button("保存自定义修改") {
            viewModel.updateCustomMarkdownOverride(markdownSourceDraft)
            isMarkdownDraftDirty = false
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .fixedSize()
        .disabled(markdownSourceDraft == rendered && record.customMarkdownOverride != nil)
    }

    // MARK: - Agent Chat Tab

    private var agentChatView: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if record.chatHistory.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(AxisTheme.brandGradient)
                                        .frame(width: 34, height: 34)
                                        .shadow(color: Color.accentColor.opacity(0.28), radius: 6, x: 0, y: 2)
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("离线会议 Agent 对话")
                                        .font(.headline)
                                    Text("基于本地大模型与会议记忆库")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Text("可直接提问当前会议细节、跨会议对比历史决策，或要求创建系统提醒事项/日历。")
                                .font(.callout)
                                .lineSpacing(2.5)
                                .foregroundStyle(.secondary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    quickPromptChip("总结所有未决争议点")
                                    quickPromptChip("列出我负责的行动项并建提醒")
                                    quickPromptChip("结合历史会议对比本次决策变化")
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            ZStack {
                                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                                RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                                    .fill(AxisTheme.subtleHeroGradient)
                            }
                            .shadow(color: .black.opacity(0.04), radius: 6, x: 0, y: 2)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AxisTheme.cardCornerRadius, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
                        )
                    } else {
                        ForEach(record.chatHistory) { msg in
                            chatMessageRow(msg)
                        }
                    }
                }
                .padding(14)
            }
            .contentMargins(.top, 0, for: .scrollContent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            let pendingCount = record.toolProposals.filter { $0.status == .pending }.count
            if pendingCount > 0 {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(.orange)
                    Text("有 \(pendingCount) 项待确认的系统行动提案")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button("查看提案") {
                        viewModel.inspectorTab = .minutes
                    }
                    .controlSize(.mini)
                    Button("一键全部批准") {
                        Task { await viewModel.approveAllPendingProposals() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.08))
            }

            Divider()

            HStack(spacing: 8) {
                TextField("向离线 Agent 提问（支持跨历史会议检索）...", text: $viewModel.chatInput)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .focused($isChatInputFocused)
                    .onSubmit {
                        Task { await viewModel.sendChatQuestion() }
                    }
                    .disabled(viewModel.isChatGenerating)

                if viewModel.isChatGenerating {
                    Button("取消") {
                        viewModel.cancelActiveTask()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                let isSendDisabled = viewModel.isChatGenerating
                    || viewModel.chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                Button {
                    Task { await viewModel.sendChatQuestion() }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isSendDisabled ? AnyShapeStyle(Color.secondary.opacity(0.2)) : AnyShapeStyle(AxisTheme.brandGradient))
                            .frame(width: 28, height: 28)
                        if viewModel.isChatGenerating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .offset(x: -0.5, y: 0.5)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isSendDisabled)
                .help("发送提问")
            }
            .padding(.leading, 12)
            .padding(.trailing, 7)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .shadow(color: .black.opacity(0.03), radius: 4, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isChatInputFocused ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.12),
                        lineWidth: isChatInputFocused ? 1.2 : 0.9
                    )
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func chatMessageRow(_ msg: AgentChatMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if msg.role == .user {
                Spacer(minLength: 40)

                VStack(alignment: .trailing, spacing: 4) {
                    Text("你")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                    Text(msg.content)
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                        .frame(alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    Color.accentColor.opacity(0.13),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.85)
                )
            } else {
                ZStack {
                    Circle()
                        .fill(AxisTheme.brandGradient)
                        .frame(width: 24, height: 24)
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text("axis-meeting")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(msg.content)
                        .lineSpacing(2.5)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .axisSurfaceCard(
                    cornerRadius: 13,
                    fillOpacity: 1.0,
                    borderColor: Color.primary.opacity(0.08),
                    shadowOpacity: 0.03
                )

                Spacer(minLength: 40)
            }
        }
    }

    private func quickPromptChip(_ text: String) -> some View {
        Button {
            viewModel.chatInput = text
            Task { await viewModel.sendChatQuestion() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkle")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.85),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.22), lineWidth: 0.85)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Edit Helpers

    private func resetTransientStateForRecord() {
        selectedSectionFilter = .all
        selectedOwnerFilter = nil
        isSummaryCopied = false
        isEditingSummary = false
        isAddingTag = false
        newTagDraft = ""

        hoveredDecisionID = nil
        editingDecisionID = nil
        editDecisionSummary = ""
        editDecisionRationale = ""
        newDecisionSummary = ""
        newDecisionRationale = ""

        hoveredActionItemID = nil
        editingActionItemID = nil
        editActionTitle = ""
        editActionOwner = ""
        editActionDue = ""
        newActionTitle = ""
        newActionOwner = "ME"
        newActionDue = ""

        collapsedTopicIDs = []
        hoveredTopicID = nil
        editingTopicTitleID = nil
        editTopicTitleDraft = ""
        newTopicTitle = ""
        hoveredKeyPoint = nil
        editingKeyPoint = nil
        editKeyPointDraft = ""
        newKeyPointDrafts = [:]

        isMarkdownDraftDirty = false
        markdownSourceDraft = viewModel.renderPreviewMarkdown(for: record)
    }

    private func saveSummaryEdit() {
        viewModel.updateOneLineSummary(summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        isEditingSummary = false
    }

    private func copySummaryToClipboard(_ summary: String) {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(trimmed, forType: .string)
        isSummaryCopied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            isSummaryCopied = false
        }
    }

    private func submitNewTag() {
        let trimmed = newTagDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            viewModel.addMinutesTag(trimmed)
        }
        newTagDraft = ""
        isAddingTag = false
    }

    private func beginEditingDecision(_ decision: DecisionItem) {
        editingDecisionID = decision.id
        editDecisionSummary = decision.summary
        editDecisionRationale = decision.rationale ?? ""
    }

    private func commitDecisionEdit(_ decision: DecisionItem) {
        let trimmedSummary = editDecisionSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSummary.isEmpty else {
            editingDecisionID = nil
            return
        }
        let trimmedRationale = editDecisionRationale.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.updateDecision(
            decisionID: decision.id,
            summary: trimmedSummary,
            rationale: trimmedRationale.isEmpty ? nil : trimmedRationale
        )
        editingDecisionID = nil
    }

    private func submitNewDecision() {
        let summary = newDecisionSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return }
        let rationale = newDecisionRationale.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.addDecision(summary: summary, rationale: rationale.isEmpty ? nil : rationale)
        newDecisionSummary = ""
        newDecisionRationale = ""
    }

    private func uniqueResolvedOwners(from items: [ActionItem]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let resolved = record.resolvedSpeakerName(for: item.owner)
            if seen.insert(resolved).inserted {
                result.append(resolved)
            }
        }
        return result
    }

    private func submitNewTopicSection() {
        let trimmed = newTopicTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.addTopicSection(title: trimmed)
        newTopicTitle = ""
    }

    private func commitTopicTitleEdit(_ topic: TopicSection) {
        let trimmed = editTopicTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != topic.title {
            viewModel.updateTopicTitle(topicID: topic.id, title: trimmed)
        }
        editingTopicTitleID = nil
    }

    private func deleteTopic(_ topicID: UUID) {
        collapsedTopicIDs.remove(topicID)
        newKeyPointDrafts.removeValue(forKey: topicID)
        if editingTopicTitleID == topicID {
            editingTopicTitleID = nil
        }
        if editingKeyPoint?.topicID == topicID {
            editingKeyPoint = nil
        }
        if hoveredKeyPoint?.topicID == topicID {
            hoveredKeyPoint = nil
        }
        viewModel.deleteTopicSection(topicID: topicID)
    }

    private func keyPointDraftBinding(for topicID: UUID) -> Binding<String> {
        Binding(
            get: { newKeyPointDrafts[topicID] ?? "" },
            set: { newKeyPointDrafts[topicID] = $0 }
        )
    }

    private func submitNewKeyPoint(for topicID: UUID) {
        let trimmed = (newKeyPointDrafts[topicID] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        viewModel.addTopicKeyPoint(topicID: topicID, point: trimmed)
        newKeyPointDrafts[topicID] = ""
    }

    private func commitKeyPointEdit(topicID: UUID, index: Int) {
        let trimmed = editKeyPointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            viewModel.updateTopicKeyPoint(topicID: topicID, pointIndex: index, newText: trimmed)
        }
        editingKeyPoint = nil
    }

    private func beginEditingActionItem(_ item: ActionItem) {
        editingActionItemID = item.id
        editActionTitle = item.title
        editActionOwner = item.owner
        editActionDue = item.dueDateText ?? ""
    }

    private func commitActionItemEdit(original: ActionItem) {
        let trimmedTitle = editActionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            editingActionItemID = nil
            return
        }
        let trimmedOwner = editActionOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDue = editActionDue.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = original
        updated.title = trimmedTitle
        updated.owner = trimmedOwner.isEmpty ? "ME" : trimmedOwner
        updated.dueDateText = trimmedDue.isEmpty ? nil : trimmedDue
        viewModel.updateActionItem(updated)
        editingActionItemID = nil
    }

    private func submitNewActionItem() {
        let title = newActionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let owner = newActionOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        let due = newActionDue.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.addActionItem(
            title: title,
            owner: owner.isEmpty ? "ME" : owner,
            dueDateText: due.isEmpty ? nil : due
        )
        newActionTitle = ""
        newActionDue = ""
    }
}

// MARK: - Rich Formatted Markdown Document Renderer

private struct FormattedMarkdownDocumentView: View {
    let markdown: String
    @State private var expandedCallouts: Set<Int> = []

    private enum Block {
        case frontmatter([(key: String, value: String)])
        case heading(level: Int, text: String)
        case taskItem(checked: Bool, text: String)
        case bullet(text: String)
        case callout(index: Int, title: String, lines: [String])
        case quote(lines: [String])
        case divider
        case paragraph(text: String)
    }

    private var parsedBlocks: [Block] {
        Self.parse(markdown: markdown)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(parsedBlocks.enumerated()), id: \.offset) { _, block in
                    renderBlock(block)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .contentMargins(.top, 0, for: .scrollContent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    @ViewBuilder
    private func renderBlock(_ block: Block) -> some View {
        switch block {
        case .frontmatter(let entries):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                            .frame(width: 22, height: 22)
                        Image(systemName: "doc.badge.gearshape")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text("文档属性 (YAML Frontmatter)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Divider()

                LazyVGrid(
                    columns: [
                        GridItem(.fixed(104), alignment: .leading),
                        GridItem(.flexible(), alignment: .leading)
                    ],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { _, item in
                        Text(item.key)
                            .font(.caption.monospaced().weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(item.value)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(14)
            .axisSurfaceCard(
                cornerRadius: 10,
                fillOpacity: 0.75,
                borderColor: Color.primary.opacity(0.09),
                shadowOpacity: 0.025
            )
            .padding(.bottom, 4)

        case .heading(let level, let text):
            switch level {
            case 1:
                VStack(alignment: .leading, spacing: 8) {
                    Text(inlineMarkdown(text))
                        .font(.title2.bold())
                        .textSelection(.enabled)
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 1)
                }
                .padding(.top, 6)
                .padding(.bottom, 4)
            case 2:
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(AxisTheme.brandGradient)
                        .frame(width: 3, height: 16)
                    Text(inlineMarkdown(text))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(.top, 14)
                .padding(.bottom, 2)
            default:
                Text(inlineMarkdown(text))
                    .font(.headline.weight(.semibold))
                    .padding(.top, 8)
                    .textSelection(.enabled)
            }

        case .taskItem(let checked, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(checked ? .green : .secondary)
                    .font(.callout)
                Text(inlineMarkdown(text))
                    .font(.body)
                    .lineSpacing(2.5)
                    .strikethrough(checked)
                    .foregroundStyle(checked ? .secondary : .primary)
                    .textSelection(.enabled)
            }
            .padding(.leading, 4)

        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                    .font(.body.bold())
                    .foregroundStyle(.secondary)
                Text(inlineMarkdown(text))
                    .font(.body)
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
            }
            .padding(.leading, 6)

        case .callout(let idx, let title, let lines):
            DisclosureGroup(
                isExpanded: Binding(
                    get: { expandedCallouts.contains(idx) },
                    set: { expand in
                        if expand { expandedCallouts.insert(idx) } else { expandedCallouts.remove(idx) }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        let cleaned = line.hasPrefix("- ") ? String(line.dropFirst(2)) : line
                        Text(inlineMarkdown(cleaned))
                            .font(.callout)
                            .lineSpacing(2.5)
                            .textSelection(.enabled)
                    }
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                            .frame(width: 20, height: 20)
                        Image(systemName: "text.quote")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(title)
                        .font(.callout.weight(.semibold))
                }
            }
            .padding(12)
            .background(
                Color.accentColor.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 0.85)
            )

        case .quote(let lines):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.accentColor.opacity(0.65))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(inlineMarkdown(line))
                            .font(.callout)
                            .lineSpacing(2.5)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
            )

        case .divider:
            Divider()
                .padding(.vertical, 6)

        case .paragraph(let text):
            Text(inlineMarkdown(text))
                .font(.body)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inlineMarkdown(_ raw: String) -> AttributedString {
        if let parsed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return parsed
        }
        return AttributedString(raw)
    }

    private static func parse(markdown: String) -> [Block] {
        let rawLines = markdown.components(separatedBy: .newlines)
        var index = 0
        var blocks: [Block] = []
        var calloutCounter = 0

        // 1. Parse optional YAML Frontmatter at top
        if rawLines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            var fmLines: [String] = []
            var cursor = 1
            var foundEnd = false
            while cursor < rawLines.count {
                if rawLines[cursor].trimmingCharacters(in: .whitespaces) == "---" {
                    foundEnd = true
                    cursor += 1
                    break
                }
                fmLines.append(rawLines[cursor])
                cursor += 1
            }
            if foundEnd {
                let entries = parseFrontmatterEntries(fmLines)
                if !entries.isEmpty {
                    blocks.append(.frontmatter(entries))
                }
                index = cursor
            }
        }

        // 2. Parse Markdown body line-by-line
        while index < rawLines.count {
            let line = rawLines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            if trimmed == "---" || trimmed == "***" {
                blocks.append(.divider)
                index += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(level: 3, text: String(trimmed.dropFirst(4))))
                index += 1
                continue
            }
            if trimmed.hasPrefix("## ") {
                blocks.append(.heading(level: 2, text: String(trimmed.dropFirst(3))))
                index += 1
                continue
            }
            if trimmed.hasPrefix("# ") {
                blocks.append(.heading(level: 1, text: String(trimmed.dropFirst(2))))
                index += 1
                continue
            }

            if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                blocks.append(.taskItem(checked: true, text: String(trimmed.dropFirst(6))))
                index += 1
                continue
            }
            if trimmed.hasPrefix("- [ ] ") {
                blocks.append(.taskItem(checked: false, text: String(trimmed.dropFirst(6))))
                index += 1
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bullet(text: String(trimmed.dropFirst(2))))
                index += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteGroup: [String] = []
                while index < rawLines.count {
                    let qTrim = rawLines[index].trimmingCharacters(in: .whitespaces)
                    guard qTrim.hasPrefix(">") else { break }
                    var content = String(qTrim.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteGroup.append(content)
                    index += 1
                }
                if let first = quoteGroup.first, first.hasPrefix("[!") {
                    let title: String
                    if let closeBracket = first.firstIndex(of: "]") {
                        var rest = String(first[first.index(after: closeBracket)...])
                        if rest.hasPrefix("-") || rest.hasPrefix("+") {
                            rest.removeFirst()
                        }
                        let cleanTitle = rest.trimmingCharacters(in: .whitespaces)
                        title = cleanTitle.isEmpty ? "折叠内容" : cleanTitle
                    } else {
                        title = first
                    }
                    blocks.append(.callout(index: calloutCounter, title: title, lines: Array(quoteGroup.dropFirst())))
                    calloutCounter += 1
                } else {
                    blocks.append(.quote(lines: quoteGroup))
                }
                continue
            }

            blocks.append(.paragraph(text: trimmed))
            index += 1
        }

        return blocks
    }

    private static func parseFrontmatterEntries(_ lines: [String]) -> [(key: String, value: String)] {
        var entries: [(key: String, value: String)] = []
        var currentKey: String?
        var currentList: [String] = []

        func flushListIfNeeded() {
            if let key = currentKey, !currentList.isEmpty {
                entries.append((key: key, value: currentList.joined(separator: " · ")))
            }
            currentKey = nil
            currentList = []
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- "), currentKey != nil {
                let item = String(trimmed.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                currentList.append(item)
            } else if let colonIdx = trimmed.firstIndex(of: ":") {
                flushListIfNeeded()
                let key = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let rawVal = String(trimmed[trimmed.index(after: colonIdx)...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                if rawVal.isEmpty {
                    currentKey = key
                } else {
                    entries.append((key: key, value: rawVal))
                }
            }
        }
        flushListIfNeeded()
        return entries
    }
}
