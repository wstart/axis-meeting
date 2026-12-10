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

    // Structured Minutes Inline Editing State
    @State private var isEditingSummary: Bool = false
    @State private var summaryDraft: String = ""

    @State private var hoveredDecisionID: UUID?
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

    private var structuredMinutesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if viewModel.isBusy && !viewModel.streamingMinutesPreview.isEmpty {
                    AxisSectionCard(
                        title: "离线大模型实时生成中...",
                        subtitle: "正在流式提炼核心结论、决策与行动项",
                        icon: "sparkles",
                        accent: .purple
                    ) {
                        Text(viewModel.streamingMinutesPreview)
                            .font(.system(.caption, design: .monospaced))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(
                                Color(nsColor: .textBackgroundColor).opacity(0.8),
                                in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                                    .strokeBorder(Color.purple.opacity(0.18), lineWidth: 0.85)
                            )
                    }
                } else if let minutes = record.minutes {
                    summaryCard(minutes)
                    decisionsCard(minutes)
                    actionItemsCard(minutes)

                    if !minutes.topics.isEmpty {
                        topicsCard(minutes)
                    }

                    if !record.toolProposals.isEmpty {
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

    private func summaryCard(_ minutes: MeetingMinutes) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 9) {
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

                Spacer(minLength: 6)

                if !minutes.modelUsed.isEmpty {
                    AxisBadgePill(
                        text: minutes.modelUsed,
                        icon: "cpu",
                        color: .purple
                    )
                }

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

                            Spacer(minLength: 4)

                            if hoveredDecisionID == decision.id {
                                Button {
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
                        .padding(.vertical, 5)
                        .padding(.horizontal, 7)
                        .background(
                            hoveredDecisionID == decision.id
                                ? Color.primary.opacity(0.04)
                                : Color.clear,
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

    private func actionItemsCard(_ minutes: MeetingMinutes) -> some View {
        AxisSectionCard(
            title: "行动项 Action Items",
            icon: "checklist",
            accent: .blue,
            countBadge: minutes.actionItems.count
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if minutes.actionItems.isEmpty {
                    Text("暂无行动项，可在下方新增待办事项与负责人。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(minutes.actionItems) { item in
                        actionItemRow(item)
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

    private func topicsCard(_ minutes: MeetingMinutes) -> some View {
        AxisSectionCard(
            title: "议题拆解",
            icon: "list.bullet.rectangle.portrait",
            accent: .indigo,
            countBadge: minutes.topics.count
        ) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(minutes.topics.enumerated()), id: \.element.id) { idx, topic in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .center, spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(Color.indigo.opacity(0.14))
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(Color.indigo.opacity(0.28), lineWidth: 0.75)
                                    )
                                Text("\(idx + 1)")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(.indigo)
                            }

                            Text(topic.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }

                        ForEach(topic.keyPoints, id: \.self) { point in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Circle()
                                    .fill(Color.indigo.opacity(0.45))
                                    .frame(width: 4.5, height: 4.5)
                                    .offset(y: -2)
                                Text(point)
                                    .font(.body)
                                    .lineSpacing(2)
                                    .textSelection(.enabled)
                            }
                            .padding(.leading, 30)
                        }

                        ForEach(topic.openQuestions, id: \.self) { q in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "questionmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .padding(.top, 2)
                                Text("待确认：\(q)")
                                    .font(.callout)
                                    .foregroundStyle(Color.orange)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.orange.opacity(0.09),
                                in: RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AxisTheme.innerCornerRadius, style: .continuous)
                                    .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.75)
                            )
                            .padding(.leading, 30)
                        }
                    }

                    if idx < minutes.topics.count - 1 {
                        Divider()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
        isEditingSummary = false
        editingActionItemID = nil
        newDecisionSummary = ""
        newDecisionRationale = ""
        newActionTitle = ""
        newActionOwner = "ME"
        newActionDue = ""
        isMarkdownDraftDirty = false
        markdownSourceDraft = viewModel.renderPreviewMarkdown(for: record)
    }

    private func saveSummaryEdit() {
        viewModel.updateOneLineSummary(summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines))
        isEditingSummary = false
    }

    private func submitNewDecision() {
        let summary = newDecisionSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return }
        let rationale = newDecisionRationale.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.addDecision(summary: summary, rationale: rationale.isEmpty ? nil : rationale)
        newDecisionSummary = ""
        newDecisionRationale = ""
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
