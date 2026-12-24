import Foundation

public struct LLMGenerationRequest: Sendable {
    public let systemPrompt: String
    public let userPrompt: String
    public let maxTokens: Int
    public let temperature: Float

    public init(
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 2048,
        temperature: Float = 0.2
    ) {
        self.systemPrompt = systemPrompt
        self.userPrompt = userPrompt
        self.maxTokens = maxTokens
        self.temperature = temperature
    }
}

public protocol LLMEngine: Sendable {
    var displayName: String { get }
    var contextWindowChars: Int { get }

    func generate(
        request: LLMGenerationRequest,
        onToken: (@Sendable (String) -> Void)?
    ) async throws -> String

    func unload() async
}

/// 流式生成纪要时的轻量结构化预览快照（供 UI 实时渲染进度而不暴露 JSON 源码）
public struct StreamingMinutesSnapshot: Sendable, Equatable {
    public let isThinking: Bool
    public let suggestedTitle: String?
    public let partialSummary: String?
    public let decisionsCount: Int
    public let actionItemsCount: Int
    public let topicsCount: Int

    public init(
        isThinking: Bool,
        suggestedTitle: String?,
        partialSummary: String?,
        decisionsCount: Int,
        actionItemsCount: Int,
        topicsCount: Int
    ) {
        self.isThinking = isThinking
        self.suggestedTitle = suggestedTitle
        self.partialSummary = partialSummary
        self.decisionsCount = decisionsCount
        self.actionItemsCount = actionItemsCount
        self.topicsCount = topicsCount
    }
}

/// 纪要生成的结构化 JSON 协议与解析器，兼容主流开源模型（含 Qwen3 `<think>...</think>` 思考段剥离）
public enum MeetingPromptBuilder {
    public static func minutesSystemPrompt(template: MarkdownTemplateStyle) -> String {
        let styleHint: String
        switch template {
        case .standard:
            styleHint = "输出标准商务/研发会议纪要，重点突出结论、核心决策、明确负责人与截止时间的行动项，以及按议题拆解的讨论要点。"
        case .technicalReview:
            styleHint = "输出技术与架构评审纪要，重点突出技术选型结论、取舍依据、风险点与遗留待确认问题。"
        case .oneOnOne:
            styleHint = "输出 1-on-1 沟通纪要，重点突出共识、反馈建议、下一步承诺与跟进事项。"
        case .concise:
            styleHint = "输出极简纪要，仅保留一句话总结、关键决策和行动项。"
        }

        return """
        你是一名严谨的本地离线会议纪要 Agent。请基于给定的会议逐字稿，严格按 JSON 输出结构化会议纪要。
        要求：
        1. 忠实于原始逐字稿，严禁编造未提及的数据、人名或截止日期；不确定的可选字段（如 rationale、dueDateText）请设为 null。
        2. 保持简体中文输出，专有名词与代码/产品英文术语保留原样。
        3. \(styleHint)
        4. 若某类条目（如 decisions、actionItems、openQuestions）在逐字稿中没有明确内容，直接输出空数组 []，严禁输出照抄字段说明的占位词（如“已拍板的决策”“负责人姓名”“未提供”“待确认问题”“关键词标签”）或 summary: null 的空对象。
        5. 只输出合法的 JSON 对象，不要包含额外解释文字；JSON 字符串值内部如需引用词语，请使用中文引号「」或“”，严禁在 JSON 字符串内部出现未转义的英文双引号 "。字段结构如下：
        {
          "suggestedTitle": "精炼准确的会议主题标题（6到18个字，不要带日期前缀）",
          "oneLineSummary": "一句话核心结论",
          "tags": ["meeting", "关键词标签"],
          "decisions": [
            {"summary": "已拍板的决策", "rationale": "决策依据，没有可为null"}
          ],
          "actionItems": [
            {"title": "具体可执行待办", "owner": "负责人姓名或Speaker标识", "dueDateText": "如 2026-12-05 或 本周五，没有可为null"}
          ],
          "topics": [
            {"title": "议题标题", "keyPoints": ["要点1", "要点2"], "openQuestions": ["待确认问题"]}
          ]
        }
        """
    }

    public static func minutesUserPrompt(
        title: String,
        transcript: String,
        relatedContext: String? = nil,
        userNotes: String = "",
        bookmarks: [MeetingBookmark] = []
    ) -> String {
        var prompt = "会议主题：\(title)\n"
        if let relatedContext, !relatedContext.isEmpty {
            prompt += "\n【相关历史会议背景参考】\n\(relatedContext)\n"
        }

        let trimmedNotes = userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty || !bookmarks.isEmpty {
            prompt += "\n【用户会中随手记与重点打点（请优先采纳进结论、决策与行动项）】\n"
            if !bookmarks.isEmpty {
                let sortedBookmarks = bookmarks.sorted { $0.timestamp < $1.timestamp }
                let bookmarkLines = sortedBookmarks
                    .map { "- [\($0.formattedTimestamp)] \($0.label)" }
                    .joined(separator: "\n")
                prompt += "重点打点：\n\(bookmarkLines)\n"
            }
            if !trimmedNotes.isEmpty {
                prompt += "用户随手记：\n\(trimmedNotes)\n"
            }
        }

        prompt += "\n【会议逐字稿】\n\(transcript)\n\n请输出严格合法的 JSON："
        return prompt
    }

    public static func chunkSummarySystemPrompt() -> String {
        """
        你是一名会议信息压缩助手。请把这一段会议逐字稿浓缩为结构化事实摘要，保留：
        - 关键结论与决定（及原因）
        - 明确行动项（含负责人与时间）
        - 讨论的核心议题、数字指标、专有名词和争议点
        使用简洁中文要点列表，不编造事实。
        """
    }

    public static func agentQASystemPrompt() -> String {
        """
        你是运行在用户 MacBook 上的纯离线会议 Agent。你可以结合当前会议逐字稿、已生成的纪要以及检索到的历史会议上下文回答问题。
        原则：
        - 先给结论，再给依据（尽量引用发言人或时间点）。
        - 如果信息在上下文中未提及，明确说明「当前记录未提及」，绝不猜测。
        - 如果用户明确要求创建提醒事项或日历日程，请在回复末尾额外输出一个 JSON 代码块：
          ```json
          {"proposals":[{"kind":"createReminder","title":"事项标题","detail":"补充说明","dueDateISO":"2026-12-05T10:00:00+08:00"}]}
          ```
          （kind 仅支持 createReminder / createCalendarEvent / exportMarkdown，不需要调用工具时不要输出该代码块。）
        """
    }

    private static let thinkingBlockPatterns = [
        #"(?i)<think>[\s\S]*?</think>"#,
        #"(?i)<\|thought\|>[\s\S]*?</\|thought\|>"#,
        #"◁think▷[\s\S]*?◁/think▷"#
    ]

    private static let unclosedThinkingPattern = #"(?i)<think>|<\|thought\|>|◁think▷"#

    private static let minutesHintKeywords: [String] = [
        "suggestedTitle", "suggested_title", "meetingTitle", "meeting_title",
        "oneLineSummary", "one_line_summary", "executiveSummary", "executive_summary",
        "summary", "conclusion", "overview",
        "decisions", "keyDecisions", "key_decisions",
        "actionItems", "action_items", "actions", "todos", "tasks", "nextSteps", "next_steps",
        "topics", "sections", "keyPoints", "key_points", "tags",
        "会议标题", "核心结论", "一句话结论", "核心决策", "行动项", "待办", "议题"
    ]

    /// 剥离 Qwen3/Qwen4/DeepSeek/Gemma 风格思考块（含未闭合思考保护）并提取正文/JSON 主体
    public static func stripThinkingAndCodeFence(_ raw: String) -> String {
        var text = raw
        for pattern in thinkingBlockPatterns {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        if let unclosedRange = text.range(of: unclosedThinkingPattern, options: .regularExpression) {
            let before = String(text[..<unclosedRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let after = String(text[unclosedRange.upperBound...])
            if let extracted = extractJSONSliceAfterUnclosedThinking(after) {
                text = before.isEmpty ? extracted : "\(before)\n\(extracted)"
            } else {
                // 未闭合思考段后没有任何 JSON 正文，舍弃思考草稿以免污染结论
                text = before
            }
        }

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let droppedFirst = lines.dropFirst()
                let droppedLast = droppedFirst.last?.trimmingCharacters(in: .whitespaces) == "```"
                    ? droppedFirst.dropLast()
                    : droppedFirst[...]
                text = droppedLast.joined(separator: "\n")
            } else {
                text = text.replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractJSONSliceAfterUnclosedThinking(_ after: String) -> String? {
        if let fenceRange = after.range(of: #"(?i)```json\s*[\{\[]"#, options: .regularExpression) {
            let fromFence = String(after[fenceRange.lowerBound...])
            if let braceIdx = fromFence.firstIndex(of: "{") {
                return String(fromFence[braceIdx...])
            }
        }
        if let genericFenceRange = after.range(of: #"```\s*\{"#, options: .regularExpression) {
            let fromFence = String(after[genericFenceRange.lowerBound...])
            if let braceIdx = fromFence.firstIndex(of: "{") {
                return String(fromFence[braceIdx...])
            }
        }

        var searchStart = after.startIndex
        while let braceIdx = after[searchStart...].firstIndex(of: "{") {
            let tail = String(after[braceIdx...])
            let looksLikeJSONObject = tail.range(of: #"^\{\s*""#, options: .regularExpression) != nil
            if looksLikeJSONObject && minutesHintKeywords.contains(where: { tail.contains($0) }) {
                return tail
            }
            searchStart = after.index(after: braceIdx)
        }
        return nil
    }

    private static let commonInvalidPlaceholders: Set<String> = [
        "null", "nil", "none", "n/a", "无", "暂无", "未提供", "未指定", "未知", "待定"
    ]

    static let titlePlaceholders: Set<String> = ["精炼准确的会议主题标题", "会议主题标题"]
    static let summaryPlaceholders: Set<String> = ["一句话核心结论"]
    static let decisionSummaryPlaceholders: Set<String> = ["已拍板的决策", "已拍板", "未拍板", "无决策"]
    static let decisionRationalePlaceholders: Set<String> = ["决策依据", "决策依据，没有可为null"]
    static let actionTitlePlaceholders: Set<String> = ["具体可执行待办", "未完成", "无"]
    static let actionOwnerPlaceholders: Set<String> = [
        "负责人姓名", "负责人姓名或Speaker标识", "未指定", "未提供", "null"
    ]
    static let actionDueDatePlaceholders: Set<String> = ["如 2026-12-05 或 本周五，没有可为null"]
    static let topicTitlePlaceholders: Set<String> = ["议题标题"]
    static let openQuestionPlaceholders: Set<String> = ["待确认问题"]
    static let tagPlaceholders: Set<String> = ["关键词标签"]

    /// 过滤空字符串、常见无效占位词、JSON 语法碎片及模板示例词
    public static func sanitizeField(
        _ value: String?,
        invalidPlaceholders: Set<String> = []
    ) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let noTrailingComma = trimmed
            .replacingOccurrences(of: #",\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if noTrailingComma.isEmpty
            || isPureJSONSyntaxToken(noTrailingComma)
            || isBareJSONKeyValueLine(trimmed)
            || noTrailingComma.lowercased() == "null" {
            return nil
        }
        let lowered = trimmed.lowercased()
        if commonInvalidPlaceholders.contains(lowered) {
            return nil
        }
        if invalidPlaceholders.contains(where: { $0.lowercased() == lowered }) {
            return nil
        }
        return trimmed
    }

    private static func isPureJSONSyntaxToken(_ value: String) -> Bool {
        let compact = value.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return true }
        let jsonSyntaxChars: Set<Character> = ["[", "]", "{", "}", ",", ":", "\""]
        return compact.allSatisfy { jsonSyntaxChars.contains($0) }
    }

    private static func isBareJSONKeyValueLine(_ value: String) -> Bool {
        value.range(of: #"^"[A-Za-z_][A-Za-z0-9_]*"\s*:"#, options: .regularExpression) != nil
    }

    private static func isPureJSONBracketLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "{" || trimmed == "}" || trimmed == "[" || trimmed == "]"
            || trimmed == "}," || trimmed == "],"
    }

    private static func isJSONFragmentLine(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let fragmentTokens: Set<String> = ["[", "{", "}", "]", "},", "],", ","]
        if fragmentTokens.contains(trimmed) {
            return true
        }
        return trimmed.range(of: #"^"[A-Za-z_][A-Za-z0-9_]*"?\s*:"#, options: .regularExpression) != nil
    }

    /// 自愈本地数据库中已保存的逐行 JSON 碎片乱码纪要
    public static func healFragmentedJSONMinutesIfNeeded(_ minutes: MeetingMinutes) -> MeetingMinutes {
        let hasActionFragments = minutes.actionItems.contains { isJSONFragmentLine($0.title) }
        let hasDecisionFragments = minutes.decisions.contains {
            isJSONFragmentLine($0.summary) || ($0.rationale.map(isJSONFragmentLine) ?? false)
        }
        let hasTopicFragments = minutes.topics.contains { topic in
            isJSONFragmentLine(topic.title)
                || topic.keyPoints.contains(where: isJSONFragmentLine)
                || topic.openQuestions.contains(where: isJSONFragmentLine)
        }

        guard hasActionFragments || hasDecisionFragments || hasTopicFragments else {
            return minutes
        }

        let healedActions = hasActionFragments
            ? healFragmentedActionItems(minutes.actionItems)
            : minutes.actionItems
        let healedDecisions = hasDecisionFragments
            ? healFragmentedDecisions(minutes.decisions)
            : minutes.decisions
        let healedTopics = hasTopicFragments
            ? healFragmentedTopics(minutes.topics)
            : minutes.topics

        return MeetingMinutes(
            suggestedTitle: minutes.suggestedTitle,
            oneLineSummary: minutes.oneLineSummary,
            decisions: healedDecisions,
            actionItems: healedActions,
            topics: healedTopics,
            tags: minutes.tags,
            relatedMeetingTitles: minutes.relatedMeetingTitles,
            generatedAt: minutes.generatedAt,
            modelUsed: minutes.modelUsed
        )
    }

    private static func parseJSONFragmentKeyValue(_ line: String) -> (key: String, value: String?)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: #"^"([A-Za-z_][A-Za-z0-9_]*)"?\s*:\s*(.*)$"#),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let keyRange = Range(match.range(at: 1), in: trimmed),
              let valRange = Range(match.range(at: 2), in: trimmed) else {
            return nil
        }

        let key = String(trimmed[keyRange])
        var rawVal = String(trimmed[valRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        if rawVal.isEmpty {
            return (key, nil)
        }

        let noComma = rawVal
            .replacingOccurrences(of: #",\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if noComma.lowercased() == "null" || noComma == "[" || noComma == "{" || noComma == "[]" || noComma == "{}" {
            return (key, nil)
        }

        if rawVal.hasPrefix("\"") {
            rawVal.removeFirst()
            if rawVal.hasSuffix("\",") {
                rawVal.removeLast(2)
            } else if rawVal.hasSuffix("\"") {
                rawVal.removeLast()
            } else if rawVal.hasSuffix(",") {
                rawVal.removeLast()
                if rawVal.hasSuffix("\"") {
                    rawVal.removeLast()
                }
            }
            let unescaped = unescapeJSONString(rawVal)
            return (key, sanitizeField(unescaped))
        }

        return (key, sanitizeField(noComma))
    }

    private static func healFragmentedActionItems(_ items: [ActionItem]) -> [ActionItem] {
        var result: [ActionItem] = []
        var pendingTitle: String?
        var pendingOwner: String?
        var pendingDue: String?

        func flushPending() {
            defer {
                pendingTitle = nil
                pendingOwner = nil
                pendingDue = nil
            }
            guard let title = sanitizeField(pendingTitle, invalidPlaceholders: actionTitlePlaceholders) else {
                return
            }
            let owner = sanitizeField(pendingOwner, invalidPlaceholders: actionOwnerPlaceholders) ?? "待认领"
            let due = sanitizeField(pendingDue, invalidPlaceholders: actionDueDatePlaceholders)
            result.append(ActionItem(title: title, owner: owner, dueDateText: due))
        }

        for item in items {
            let trimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isJSONFragmentLine(trimmed) else {
                flushPending()
                result.append(item)
                continue
            }

            if isPureJSONBracketLine(trimmed) || trimmed == "," {
                flushPending()
                continue
            }

            if let kv = parseJSONFragmentKeyValue(trimmed) {
                let lowerKey = kv.key.lowercased()
                if actionTitleAliases.contains(where: { $0.lowercased() == lowerKey }) {
                    if pendingTitle != nil {
                        flushPending()
                    }
                    pendingTitle = kv.value
                } else if actionOwnerAliases.contains(where: { $0.lowercased() == lowerKey }) {
                    pendingOwner = kv.value
                } else if actionDueAliases.contains(where: { $0.lowercased() == lowerKey }) {
                    pendingDue = kv.value
                }
            }
        }

        flushPending()
        return result
    }

    private static func healFragmentedDecisions(_ items: [DecisionItem]) -> [DecisionItem] {
        var result: [DecisionItem] = []
        var pendingSummary: String?
        var pendingRationale: String?

        func flushPending() {
            defer {
                pendingSummary = nil
                pendingRationale = nil
            }
            guard let summary = sanitizeField(pendingSummary, invalidPlaceholders: decisionSummaryPlaceholders) else {
                return
            }
            let rationale = sanitizeField(pendingRationale, invalidPlaceholders: decisionRationalePlaceholders)
            result.append(DecisionItem(summary: summary, rationale: rationale))
        }

        for item in items {
            let trimmed = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isJSONFragmentLine(trimmed) else {
                flushPending()
                let cleanRationale: String?
                if let rationale = item.rationale, isJSONFragmentLine(rationale) {
                    cleanRationale = nil
                } else {
                    cleanRationale = item.rationale
                }
                result.append(DecisionItem(id: item.id, summary: item.summary, rationale: cleanRationale))
                continue
            }

            if isPureJSONBracketLine(trimmed) || trimmed == "," {
                flushPending()
                continue
            }

            if let kv = parseJSONFragmentKeyValue(trimmed) {
                let lowerKey = kv.key.lowercased()
                if decisionSummaryAliases.contains(where: { $0.lowercased() == lowerKey }) {
                    if pendingSummary != nil {
                        flushPending()
                    }
                    pendingSummary = kv.value
                } else if decisionRationaleAliases.contains(where: { $0.lowercased() == lowerKey }) {
                    pendingRationale = kv.value
                }
            }
        }

        flushPending()
        return result
    }

    private static func healFragmentedTopics(_ topics: [TopicSection]) -> [TopicSection] {
        func cleanTopicList(_ lines: [String], extraPlaceholders: Set<String> = []) -> [String] {
            lines.compactMap { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if isJSONFragmentLine(trimmed) {
                    return nil
                }
                var normalized = trimmed
                if normalized.hasPrefix("\"") && (normalized.hasSuffix("\",") || normalized.hasSuffix("\"")) {
                    normalized.removeFirst()
                    if normalized.hasSuffix("\",") {
                        normalized.removeLast(2)
                    } else if normalized.hasSuffix("\"") {
                        normalized.removeLast()
                    }
                    normalized = unescapeJSONString(normalized)
                }
                return sanitizeField(normalized, invalidPlaceholders: extraPlaceholders)
            }
        }

        return topics.compactMap { topic in
            let cleanPoints = cleanTopicList(topic.keyPoints)
            let cleanQuestions = cleanTopicList(topic.openQuestions, extraPlaceholders: openQuestionPlaceholders)
            let rawTitle = topic.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let isFragmentTitle = isJSONFragmentLine(rawTitle)
                || (rawTitle.hasPrefix("\"") && rawTitle.hasSuffix("\""))

            let cleanTitle: String?
            if isFragmentTitle {
                if cleanPoints.isEmpty && cleanQuestions.isEmpty {
                    return nil
                }
                cleanTitle = rawTitle.lowercased().contains("question") ? "待确认问题" : "补充议题"
            } else {
                cleanTitle = sanitizeField(rawTitle, invalidPlaceholders: topicTitlePlaceholders)
            }

            if cleanTitle == nil && cleanPoints.isEmpty && cleanQuestions.isEmpty {
                return nil
            }
            return TopicSection(
                id: topic.id,
                title: cleanTitle ?? "补充议题",
                keyPoints: cleanPoints,
                openQuestions: cleanQuestions
            )
        }
    }

    static func sanitizeMinutes(_ minutes: MeetingMinutes) -> MeetingMinutes {
        let cleanTitle = sanitizeField(minutes.suggestedTitle, invalidPlaceholders: titlePlaceholders)
        let cleanSummary = sanitizeField(minutes.oneLineSummary, invalidPlaceholders: summaryPlaceholders) ?? ""

        let cleanDecisions: [DecisionItem] = minutes.decisions.compactMap { item in
            guard let summary = sanitizeField(item.summary, invalidPlaceholders: decisionSummaryPlaceholders) else {
                return nil
            }
            let rationale = sanitizeField(item.rationale, invalidPlaceholders: decisionRationalePlaceholders)
            return DecisionItem(id: item.id, summary: summary, rationale: rationale)
        }

        let cleanActions: [ActionItem] = minutes.actionItems.compactMap { item in
            guard let title = sanitizeField(item.title, invalidPlaceholders: actionTitlePlaceholders) else {
                return nil
            }
            let owner = sanitizeField(item.owner, invalidPlaceholders: actionOwnerPlaceholders) ?? "待认领"
            let dueDateText = sanitizeField(item.dueDateText, invalidPlaceholders: actionDueDatePlaceholders)
            return ActionItem(
                id: item.id,
                title: title,
                owner: owner,
                dueDateText: dueDateText,
                isCompleted: item.isCompleted,
                exportedToReminders: item.exportedToReminders
            )
        }

        let cleanTopics: [TopicSection] = minutes.topics.compactMap { topic in
            let cleanPoints = topic.keyPoints.compactMap { sanitizeField($0) }
            let cleanQuestions = topic.openQuestions.compactMap {
                sanitizeField($0, invalidPlaceholders: openQuestionPlaceholders)
            }
            let cleanTopicTitle = sanitizeField(topic.title, invalidPlaceholders: topicTitlePlaceholders)
            if cleanTopicTitle == nil && cleanPoints.isEmpty && cleanQuestions.isEmpty {
                return nil
            }
            return TopicSection(
                id: topic.id,
                title: cleanTopicTitle ?? "补充议题",
                keyPoints: cleanPoints,
                openQuestions: cleanQuestions
            )
        }

        var seenTags = Set<String>()
        var cleanTags: [String] = []
        for rawTag in minutes.tags {
            if let tag = sanitizeField(rawTag, invalidPlaceholders: tagPlaceholders),
               seenTags.insert(tag).inserted {
                cleanTags.append(tag)
            }
        }
        if cleanTags.isEmpty {
            cleanTags = ["meeting"]
        }

        return MeetingMinutes(
            suggestedTitle: cleanTitle,
            oneLineSummary: cleanSummary,
            decisions: cleanDecisions,
            actionItems: cleanActions,
            topics: cleanTopics,
            tags: cleanTags,
            relatedMeetingTitles: minutes.relatedMeetingTitles,
            generatedAt: minutes.generatedAt,
            modelUsed: minutes.modelUsed
        )
    }

    private static let containerWrapperKeys = [
        "minutes", "meeting_minutes", "meetingMinutes", "data", "result"
    ]
    private static let titleAliases = [
        "suggestedTitle", "suggested_title", "title", "meetingTitle", "meeting_title", "标题", "会议标题", "主题"
    ]
    private static let summaryAliases = [
        "oneLineSummary", "one_line_summary", "summary", "conclusion",
        "executiveSummary", "executive_summary", "overview",
        "一句话结论", "核心结论", "会议结论", "结论", "摘要"
    ]
    private static let tagAliases = ["tags", "keywords", "labels", "标签", "关键词"]
    private static let decisionAliases = ["decisions", "keyDecisions", "key_decisions", "conclusions", "核心决策", "决策"]
    private static let decisionSummaryAliases = ["summary", "decision", "title", "content", "text", "结论", "决策"]
    private static let decisionRationaleAliases = ["rationale", "reason", "basis", "detail", "依据", "原因"]
    private static let actionAliases = [
        "actionItems", "action_items", "actions", "todos", "tasks", "nextSteps", "next_steps", "行动项", "待办", "待办事项"
    ]
    private static let actionTitleAliases = [
        "title", "task", "action", "content", "summary", "description", "事项", "内容"
    ]
    private static let actionOwnerAliases = ["owner", "assignee", "responsible", "person", "speaker", "负责人"]
    private static let actionDueAliases = [
        "dueDateText", "due_date", "dueDate", "due", "deadline", "time", "截止日期", "截止时间"
    ]
    private static let topicAliases = ["topics", "sections", "agenda", "discussions", "议题", "议题拆解", "讨论要点"]
    private static let topicTitleAliases = ["title", "topic", "name", "heading", "议题"]
    private static let topicKeyPointAliases = [
        "keyPoints", "key_points", "points", "bullets", "items", "details", "summary", "要点"
    ]
    private static let topicOpenQuestionAliases = [
        "openQuestions", "open_questions", "questions", "unresolved", "issues", "risks", "待确认", "待确认问题", "遗留问题"
    ]
    private static let topLevelHighlightsAliases = ["keyPoints", "key_points", "highlights", "points", "讨论要点"]

    public static func parseMinutesJSON(_ raw: String, modelUsed: String) -> MeetingMinutes {
        let cleaned = stripThinkingAndCodeFence(raw)
        guard !cleaned.isEmpty else {
            return parseMarkdownFallback(cleaned, modelUsed: modelUsed)
        }

        let jsonCandidates = extractJSONCandidates(from: cleaned)
        for candidate in jsonCandidates {
            guard let rootDict = parseJSONDictionary(from: candidate) else { continue }
            let dict = unwrapMinutesDictionary(rootDict)
            if let minutes = buildMinutes(from: dict, modelUsed: modelUsed) {
                return sanitizeMinutes(minutes)
            }
        }

        if let salvaged = salvageMinutesFromBrokenJSON(cleaned, modelUsed: modelUsed) {
            return salvaged
        }

        return parseMarkdownFallback(cleaned, modelUsed: modelUsed)
    }

    /// 轻量级流式生成预览提取：检测思考状态、已生成的标题/摘要及各区块条目数
    public static func inspectStreamingPreview(_ raw: String) -> StreamingMinutesSnapshot {
        var withoutClosed = raw
        for pattern in thinkingBlockPatterns {
            withoutClosed = withoutClosed.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        var isThinking = false
        if let unclosedRange = withoutClosed.range(of: unclosedThinkingPattern, options: .regularExpression) {
            let after = String(withoutClosed[unclosedRange.upperBound...])
            isThinking = (extractJSONSliceAfterUnclosedThinking(after) == nil)
        }

        let cleaned = stripThinkingAndCodeFence(raw)
        let title = extractStreamingJSONString(forKeys: titleAliases, in: cleaned)
            .flatMap { sanitizeField($0, invalidPlaceholders: titlePlaceholders) }
        let summary = extractStreamingJSONString(forKeys: summaryAliases, in: cleaned)
            .flatMap { sanitizeField($0, invalidPlaceholders: summaryPlaceholders) }

        return StreamingMinutesSnapshot(
            isThinking: isThinking,
            suggestedTitle: title,
            partialSummary: summary,
            decisionsCount: countStreamingArrayItems(forKeys: decisionAliases, in: cleaned),
            actionItemsCount: countStreamingArrayItems(forKeys: actionAliases, in: cleaned),
            topicsCount: countStreamingArrayItems(forKeys: topicAliases, in: cleaned)
        )
    }

    private static func extractStreamingJSONString(forKeys keys: [String], in text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let escapedKeys = keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = #""(?:"# + escapedKeys + #")"\s*:\s*"((?:[^"\\]|\\.)*)(?:"|$)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let valueRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let rawValue = String(text[valueRange])
        return unescapeJSONString(rawValue).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unescapeJSONString(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.count)
        let chars = Array(raw)
        var idx = 0
        while idx < chars.count {
            let ch = chars[idx]
            if ch == "\\", idx + 1 < chars.count {
                let next = chars[idx + 1]
                switch next {
                case "n":
                    result.append(" ")
                    idx += 2
                    continue
                case "r":
                    idx += 2
                    continue
                case "t":
                    result.append(" ")
                    idx += 2
                    continue
                case "\"":
                    result.append("\"")
                    idx += 2
                    continue
                case "\\":
                    result.append("\\")
                    idx += 2
                    continue
                case "/":
                    result.append("/")
                    idx += 2
                    continue
                default:
                    break
                }
            }
            result.append(ch)
            idx += 1
        }
        return result
    }

    private static func countStreamingArrayItems(forKeys keys: [String], in text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let escapedKeys = keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = #""(?:"# + escapedKeys + #")"\s*:\s*\["#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let startRange = Range(match.range, in: text) else {
            return 0
        }

        var bracketDepth = 1
        var braceDepth = 0
        var inString = false
        var escaped = false
        var objectCount = 0
        var stringElementCount = 0

        for ch in text[startRange.upperBound...] {
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }

            switch ch {
            case "\"":
                inString = true
                if bracketDepth == 1 && braceDepth == 0 {
                    stringElementCount += 1
                }
            case "{":
                if bracketDepth == 1 && braceDepth == 0 {
                    objectCount += 1
                }
                braceDepth += 1
            case "}":
                braceDepth = max(0, braceDepth - 1)
            case "[":
                bracketDepth += 1
            case "]":
                bracketDepth -= 1
                if bracketDepth == 0 {
                    return max(objectCount, stringElementCount)
                }
            default:
                break
            }
        }
        return max(objectCount, stringElementCount)
    }

    private static func extractJSONCandidates(from cleaned: String) -> [String] {
        var candidates: [String] = []
        if let fenceRegex = try? NSRegularExpression(pattern: #"```(?:json)?\s*([\s\S]*?)```"#, options: [.caseInsensitive]) {
            let matches = fenceRegex.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned))
            for match in matches {
                if let range = Range(match.range(at: 1), in: cleaned) {
                    let fenced = String(cleaned[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fenced.isEmpty && !candidates.contains(fenced) {
                        candidates.append(fenced)
                    }
                }
            }
        }

        if let firstBrace = cleaned.firstIndex(of: "{") {
            let fullFromFirstBrace = String(cleaned[firstBrace...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let lastBrace = cleaned.lastIndex(of: "}"), firstBrace <= lastBrace {
                let span = String(cleaned[firstBrace...lastBrace])
                let afterLastBrace = String(cleaned[cleaned.index(after: lastBrace)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if (!afterLastBrace.isEmpty || isJSONStructurallyUnclosed(span)), !fullFromFirstBrace.isEmpty {
                    if let existingIdx = candidates.firstIndex(of: fullFromFirstBrace) {
                        candidates.remove(at: existingIdx)
                    }
                    candidates.insert(fullFromFirstBrace, at: 0)
                }

                if !candidates.contains(span) {
                    candidates.append(span)
                }

                var searchIdx = cleaned.index(after: firstBrace)
                while searchIdx < lastBrace, let nextBrace = cleaned[searchIdx...lastBrace].firstIndex(of: "{") {
                    let sub = String(cleaned[nextBrace...lastBrace])
                    if sub.range(of: #"^\{\s*""#, options: .regularExpression) != nil && !candidates.contains(sub) {
                        candidates.append(sub)
                        if candidates.count >= 6 { break }
                    }
                    searchIdx = cleaned.index(after: nextBrace)
                }
            } else if !fullFromFirstBrace.isEmpty {
                candidates.insert(fullFromFirstBrace, at: 0)
            }
        }
        return candidates
    }

    private static func isJSONStructurallyUnclosed(_ input: String) -> Bool {
        var inString = false
        var escaped = false
        var stack: [Character] = []

        for ch in input {
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }

            switch ch {
            case "\"":
                inString = true
            case "{", "[":
                stack.append(ch)
            case "}":
                if stack.last == "{" { _ = stack.popLast() }
            case "]":
                if stack.last == "[" { _ = stack.popLast() }
            default:
                break
            }
        }
        return inString || !stack.isEmpty
    }

    private static func parseJSONDictionary(from candidate: String) -> [String: Any]? {
        let closedOnly = closeTruncatedJSON(candidate)
        let repairedAndClosed = closeTruncatedJSON(repairUnescapedInnerQuotesInJSON(candidate))
        let attempts = [
            candidate,
            removeTrailingCommasOutsideStrings(candidate),
            removeTrailingCommasOutsideStrings(escapeRawControlCharsInJSONStrings(candidate)),
            removeTrailingCommasOutsideStrings(closedOnly),
            removeTrailingCommasOutsideStrings(escapeRawControlCharsInJSONStrings(closedOnly)),
            removeTrailingCommasOutsideStrings(repairedAndClosed),
            removeTrailingCommasOutsideStrings(escapeRawControlCharsInJSONStrings(repairedAndClosed))
        ]
        for text in attempts {
            if let data = text.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
               let dict = obj as? [String: Any] {
                return dict
            }
        }
        return nil
    }

    /// 修复 JSON 字符串内部未转义的英文双引号 `"`
    private static func repairUnescapedInnerQuotesInJSON(_ input: String) -> String {
        enum ContainerState {
            case object(expectingKey: Bool)
            case array
        }

        let chars = Array(input)
        var result = ""
        result.reserveCapacity(chars.count + 16)

        var stack: [ContainerState] = []
        var inString = false
        var escaped = false
        var currentStringIsKey = false
        var idx = 0

        while idx < chars.count {
            let ch = chars[idx]

            if inString {
                if escaped {
                    result.append(ch)
                    escaped = false
                    idx += 1
                    continue
                }
                if ch == "\\" {
                    result.append(ch)
                    escaped = true
                    idx += 1
                    continue
                }
                if ch == "\"" {
                    var lookahead = idx + 1
                    while lookahead < chars.count && chars[lookahead].isWhitespace {
                        lookahead += 1
                    }
                    let nextChar: Character? = lookahead < chars.count ? chars[lookahead] : nil

                    var isValidClosingQuote = false
                    if currentStringIsKey {
                        isValidClosingQuote = (nextChar == ":")
                    } else if nextChar == nil || nextChar == "}" || nextChar == "]" {
                        isValidClosingQuote = true
                    } else if nextChar == "," {
                        var commaAhead = lookahead + 1
                        while commaAhead < chars.count && chars[commaAhead].isWhitespace {
                            commaAhead += 1
                        }
                        let afterComma: Character? = commaAhead < chars.count ? chars[commaAhead] : nil
                        if let afterComma {
                            switch stack.last {
                            case .object:
                                isValidClosingQuote = (afterComma == "\"" || afterComma == "}")
                            case .array:
                                isValidClosingQuote = (
                                    afterComma == "\"" || afterComma == "{" || afterComma == "["
                                        || afterComma == "]" || afterComma == "t" || afterComma == "f"
                                        || afterComma == "n" || afterComma == "-"
                                        || (afterComma.isASCII && afterComma.isNumber)
                                )
                            case nil:
                                isValidClosingQuote = true
                            }
                        } else {
                            // 逗号位于截断末尾
                            isValidClosingQuote = true
                        }
                    }

                    if isValidClosingQuote {
                        result.append("\"")
                        inString = false
                        currentStringIsKey = false
                    } else {
                        result.append("\\\"")
                    }
                    idx += 1
                    continue
                }

                result.append(ch)
                idx += 1
                continue
            }

            switch ch {
            case "\"":
                inString = true
                if case .object(let expectingKey) = stack.last {
                    currentStringIsKey = expectingKey
                } else {
                    currentStringIsKey = false
                }
            case "{":
                stack.append(.object(expectingKey: true))
            case "[":
                stack.append(.array)
            case "}":
                if case .object = stack.last {
                    _ = stack.popLast()
                }
            case "]":
                if case .array = stack.last {
                    _ = stack.popLast()
                }
            case ":":
                if case .object = stack.last {
                    stack[stack.count - 1] = .object(expectingKey: false)
                }
            case ",":
                if case .object = stack.last {
                    stack[stack.count - 1] = .object(expectingKey: true)
                }
            default:
                break
            }

            result.append(ch)
            idx += 1
        }

        return result
    }

    /// 自动补全被 `max_tokens` 截断的 JSON 末尾引号、悬空键值与缺失括号
    private static func closeTruncatedJSON(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") else { return input }

        var inString = false
        var escaped = false
        var stack: [Character] = []

        for ch in trimmed {
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }

            switch ch {
            case "\"":
                inString = true
            case "{", "[":
                stack.append(ch)
            case "}":
                if stack.last == "{" { _ = stack.popLast() }
            case "]":
                if stack.last == "[" { _ = stack.popLast() }
            default:
                break
            }
        }

        if stack.isEmpty && !inString {
            return input
        }

        var repaired = trimmed
        if inString {
            if escaped && repaired.hasSuffix("\\") {
                repaired.removeLast()
            }
            repaired.append("\"")
        }

        repaired = repaired.trimmingCharacters(in: .whitespacesAndNewlines)

        if stack.last == "{" {
            if repaired.range(of: #":\s*$"#, options: .regularExpression) != nil {
                repaired.append(" null")
            } else if let partialLiteralRange = repaired.range(
                of: #"(?<=:)\s*(?:t|tr|tru|f|fa|fal|fals|n|nu|nul|-)\s*$"#,
                options: .regularExpression
            ) {
                repaired.replaceSubrange(partialLiteralRange, with: " null")
            } else if let danglingPairRange = repaired.range(
                of: #",\s*"(?:[^"\\]|\\.)*"\s*$"#,
                options: .regularExpression
            ) {
                repaired.removeSubrange(danglingPairRange)
            } else if let firstDanglingKeyRange = repaired.range(
                of: #"(?<=\{)\s*"(?:[^"\\]|\\.)*"\s*$"#,
                options: .regularExpression
            ) {
                repaired.removeSubrange(firstDanglingKeyRange)
            }
        } else if stack.last == "[" {
            if let partialArrayLiteralRange = repaired.range(
                of: #"(?:,|(?<=\[))\s*(?:t|tr|tru|f|fa|fal|fals|n|nu|nul|-)\s*$"#,
                options: .regularExpression
            ) {
                repaired.removeSubrange(partialArrayLiteralRange)
            }
        }

        repaired = repaired.replacingOccurrences(of: #",\s*$"#, with: "", options: .regularExpression)

        for opener in stack.reversed() {
            repaired.append(opener == "{" ? "}" : "]")
        }
        return repaired
    }

    /// 当 JSON 修复后仍无法整块反序列化时，按结构化字段与区块抢救提取纪要，防止疑似 JSON 文本跌落到逐行 Markdown 拆解
    private static func salvageMinutesFromBrokenJSON(_ text: String, modelUsed: String) -> MeetingMinutes? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstBrace = trimmed.firstIndex(of: "{"),
              looksLikeJSONMinutes(trimmed) else {
            return nil
        }

        let jsonSlice = String(trimmed[firstBrace...])
        let repaired = repairUnescapedInnerQuotesInJSON(jsonSlice)
        let topLevelOnly = extractTopLevelJSONScalarsRegion(from: repaired)

        let suggestedTitle = extractStreamingJSONString(forKeys: titleAliases, in: topLevelOnly)
            ?? extractStreamingJSONString(
                forKeys: ["suggestedTitle", "suggested_title", "meetingTitle", "meeting_title", "会议标题"],
                in: repaired
            )
        let oneLineSummary = extractStreamingJSONString(forKeys: summaryAliases, in: topLevelOnly)
            ?? extractStreamingJSONString(
                forKeys: [
                    "oneLineSummary", "one_line_summary", "executiveSummary", "executive_summary",
                    "一句话结论", "核心结论"
                ],
                in: repaired
            )
            ?? ""

        var tags: [String] = []
        if let tagsSlice = extractArraySlice(forKeys: tagAliases, in: repaired) {
            tags = extractJSONStringLiterals(in: tagsSlice)
        } else if let tagRegex = try? NSRegularExpression(pattern: #""tags"\s*:\s*\[([^\]]*)"#, options: [.caseInsensitive]),
                  let match = tagRegex.firstMatch(in: repaired, range: NSRange(repaired.startIndex..., in: repaired)),
                  let range = Range(match.range(at: 1), in: repaired) {
            tags = extractJSONStringLiterals(in: String(repaired[range]))
        }

        var decisions: [DecisionItem] = []
        if let decisionsSlice = extractArraySlice(forKeys: decisionAliases, in: repaired) {
            let blocks = extractObjectBlocks(in: decisionsSlice)
            if !blocks.isEmpty {
                for block in blocks {
                    if let summary = extractStreamingJSONString(forKeys: decisionSummaryAliases, in: block) {
                        let rationale = extractStreamingJSONString(forKeys: decisionRationaleAliases, in: block)
                        decisions.append(DecisionItem(summary: summary, rationale: rationale))
                    }
                }
            } else {
                for line in extractJSONStringLiterals(in: decisionsSlice) {
                    decisions.append(DecisionItem(summary: line, rationale: nil))
                }
            }
        }

        var actionItems: [ActionItem] = []
        if let actionsSlice = extractArraySlice(forKeys: actionAliases, in: repaired) {
            let blocks = extractObjectBlocks(in: actionsSlice)
            if !blocks.isEmpty {
                for block in blocks {
                    guard let title = extractStreamingJSONString(forKeys: actionTitleAliases, in: block) else {
                        continue
                    }
                    let owner = extractStreamingJSONString(forKeys: actionOwnerAliases, in: block) ?? ""
                    let dueRaw = extractStreamingJSONString(forKeys: actionDueAliases, in: block)
                    let due = (dueRaw?.lowercased() == "null") ? nil : dueRaw
                    actionItems.append(ActionItem(title: title, owner: owner, dueDateText: due))
                }
            } else {
                for line in extractJSONStringLiterals(in: actionsSlice) {
                    actionItems.append(parseActionString(line))
                }
            }
        }

        var topics: [TopicSection] = []
        if let topicsSlice = extractArraySlice(forKeys: topicAliases, in: repaired) {
            let blocks = extractObjectBlocks(in: topicsSlice)
            for block in blocks {
                let title = extractStreamingJSONString(forKeys: topicTitleAliases, in: block) ?? ""
                let keyPoints = extractArraySlice(forKeys: topicKeyPointAliases, in: block)
                    .map { extractJSONStringLiterals(in: $0) } ?? []
                let openQuestions = extractArraySlice(forKeys: topicOpenQuestionAliases, in: block)
                    .map { extractJSONStringLiterals(in: $0) } ?? []
                topics.append(TopicSection(title: title, keyPoints: keyPoints, openQuestions: openQuestions))
            }
        }

        return sanitizeMinutes(
            MeetingMinutes(
                suggestedTitle: suggestedTitle,
                oneLineSummary: oneLineSummary,
                decisions: decisions,
                actionItems: actionItems,
                topics: topics,
                tags: tags,
                generatedAt: Date(),
                modelUsed: modelUsed
            )
        )
    }

    private static func looksLikeJSONMinutes(_ text: String) -> Bool {
        guard text.contains("{") else { return false }
        let keys = titleAliases + summaryAliases + tagAliases + decisionAliases + actionAliases + topicAliases
        let escapedKeys = keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = #""(?:"# + escapedKeys + #")"\s*:"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func extractTopLevelJSONScalarsRegion(from text: String) -> String {
        var result = ""
        result.reserveCapacity(min(text.count, 1024))
        var inString = false
        var escaped = false
        var braceDepth = 0
        var bracketDepth = 0

        for ch in text {
            if inString {
                if braceDepth == 1 && bracketDepth == 0 {
                    result.append(ch)
                }
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }

            switch ch {
            case "\"":
                inString = true
                if braceDepth == 1 && bracketDepth == 0 {
                    result.append(ch)
                }
            case "{":
                braceDepth += 1
                if braceDepth == 1 && bracketDepth == 0 {
                    result.append(ch)
                }
            case "}":
                if braceDepth == 1 && bracketDepth == 0 {
                    result.append(ch)
                }
                braceDepth = max(0, braceDepth - 1)
            case "[":
                bracketDepth += 1
            case "]":
                bracketDepth = max(0, bracketDepth - 1)
            default:
                if braceDepth == 1 && bracketDepth == 0 {
                    result.append(ch)
                }
            }
        }
        return result
    }

    private static func extractArraySlice(forKeys keys: [String], in text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let escapedKeys = keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = #""(?:"# + escapedKeys + #")"\s*:\s*\["#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let startRange = Range(match.range, in: text) else {
            return nil
        }

        var bracketDepth = 1
        var inString = false
        var escaped = false
        let sliceStart = startRange.upperBound
        var idx = sliceStart

        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                idx = text.index(after: idx)
                continue
            }

            switch ch {
            case "\"":
                inString = true
            case "[":
                bracketDepth += 1
            case "]":
                bracketDepth -= 1
                if bracketDepth == 0 {
                    return String(text[sliceStart..<idx])
                }
            default:
                break
            }
            idx = text.index(after: idx)
        }
        return String(text[sliceStart...])
    }

    private static func extractObjectBlocks(in arraySlice: String) -> [String] {
        var blocks: [String] = []
        var inString = false
        var escaped = false
        var braceDepth = 0
        var blockStart: String.Index?

        var idx = arraySlice.startIndex
        while idx < arraySlice.endIndex {
            let ch = arraySlice[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                idx = arraySlice.index(after: idx)
                continue
            }

            switch ch {
            case "\"":
                inString = true
            case "{":
                if braceDepth == 0 {
                    blockStart = idx
                }
                braceDepth += 1
            case "}":
                if braceDepth > 0 {
                    braceDepth -= 1
                    if braceDepth == 0, let start = blockStart {
                        blocks.append(String(arraySlice[start...idx]))
                        blockStart = nil
                    }
                }
            default:
                break
            }
            idx = arraySlice.index(after: idx)
        }

        if let start = blockStart {
            blocks.append(String(arraySlice[start...]))
        }
        return blocks
    }

    private static func extractJSONStringLiterals(in slice: String) -> [String] {
        var results: [String] = []
        var inString = false
        var escaped = false
        var current = ""

        for ch in slice {
            if inString {
                if escaped {
                    switch ch {
                    case "n": current.append(" ")
                    case "r": break
                    case "t": current.append(" ")
                    case "\"": current.append("\"")
                    case "\\": current.append("\\")
                    case "/": current.append("/")
                    default:
                        current.append("\\")
                        current.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                    results.append(current)
                    current = ""
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" {
                inString = true
                current = ""
            }
        }

        if inString && !current.isEmpty {
            results.append(current)
        }
        return results
    }

    private static func escapeRawControlCharsInJSONStrings(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var inString = false
        var escaped = false
        let scalars = Array(input.unicodeScalars)
        var idx = 0

        while idx < scalars.count {
            let scalar = scalars[idx]
            if inString {
                if escaped {
                    result.unicodeScalars.append(scalar)
                    escaped = false
                } else if scalar == "\\" {
                    result.unicodeScalars.append(scalar)
                    escaped = true
                } else if scalar == "\"" {
                    result.unicodeScalars.append(scalar)
                    inString = false
                } else if scalar == "\r" {
                    if idx + 1 < scalars.count && scalars[idx + 1] == "\n" {
                        result.append("\\n")
                        idx += 1
                    } else {
                        result.append("\\r")
                    }
                } else if scalar == "\n" {
                    result.append("\\n")
                } else if scalar == "\t" {
                    result.append("\\t")
                } else {
                    result.unicodeScalars.append(scalar)
                }
            } else {
                if scalar == "\"" {
                    inString = true
                }
                result.unicodeScalars.append(scalar)
            }
            idx += 1
        }
        return result
    }

    private static func removeTrailingCommasOutsideStrings(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var inString = false
        var escaped = false
        let chars = Array(input)
        var idx = 0

        while idx < chars.count {
            let ch = chars[idx]
            if inString {
                result.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                idx += 1
                continue
            }

            if ch == "\"" {
                inString = true
                result.append(ch)
                idx += 1
                continue
            }

            if ch == "," {
                var lookahead = idx + 1
                while lookahead < chars.count && chars[lookahead].isWhitespace {
                    lookahead += 1
                }
                if lookahead < chars.count && (chars[lookahead] == "}" || chars[lookahead] == "]") {
                    idx += 1
                    continue
                }
            }

            result.append(ch)
            idx += 1
        }
        return result
    }

    private static func unwrapMinutesDictionary(_ dict: [String: Any]) -> [String: Any] {
        var current = dict
        for _ in 0..<2 {
            if hasAnyMinutesKey(in: current) {
                return current
            }
            if let nested = lookupValue(in: current, aliases: containerWrapperKeys) as? [String: Any] {
                current = nested
            } else {
                break
            }
        }
        return current
    }

    private static func lookupValue(in dict: [String: Any], aliases: [String]) -> Any? {
        for key in aliases {
            if let val = dict[key], !(val is NSNull) {
                return val
            }
        }
        let lowerMap: [String: Any] = Dictionary(
            dict.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        for key in aliases {
            if let val = lowerMap[key.lowercased()], !(val is NSNull) {
                return val
            }
        }
        return nil
    }

    private static func hasAnyMinutesKey(in dict: [String: Any]) -> Bool {
        let allAliases = titleAliases + summaryAliases + tagAliases + decisionAliases
            + actionAliases + topicAliases + topLevelHighlightsAliases + topicOpenQuestionAliases
        let lowerKeys = Set(dict.keys.map { $0.lowercased() })
        return allAliases.contains { lowerKeys.contains($0.lowercased()) }
    }

    private static func stringValue(from value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        return str
    }

    private static func stringArray(from value: Any?, splitStringBySeparators: Bool = false) -> [String] {
        if let arr = value as? [Any] {
            return arr.compactMap { item -> String? in
                if let str = item as? String {
                    return str
                }
                if let dict = item as? [String: Any] {
                    return stringValue(from: lookupValue(in: dict, aliases: ["text", "point", "content", "summary", "title", "name"]))
                }
                return nil
            }
        }
        if let single = value as? String {
            if splitStringBySeparators {
                return single
                    .components(separatedBy: CharacterSet(charactersIn: ",，、;；"))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        return []
    }

    private static func buildMinutes(from dict: [String: Any], modelUsed: String) -> MeetingMinutes? {
        guard hasAnyMinutesKey(in: dict) else { return nil }

        let suggestedTitle = stringValue(from: lookupValue(in: dict, aliases: titleAliases))
        let oneLineSummary = stringValue(from: lookupValue(in: dict, aliases: summaryAliases)) ?? ""
        let tags = stringArray(from: lookupValue(in: dict, aliases: tagAliases), splitStringBySeparators: true)

        var decisions: [DecisionItem] = []
        if let rawDecisions = lookupValue(in: dict, aliases: decisionAliases) as? [Any] {
            for item in rawDecisions {
                if let text = item as? String {
                    decisions.append(DecisionItem(summary: text, rationale: nil))
                } else if let obj = item as? [String: Any] {
                    let summary = stringValue(from: lookupValue(in: obj, aliases: decisionSummaryAliases)) ?? ""
                    let rationale = stringValue(from: lookupValue(in: obj, aliases: decisionRationaleAliases))
                    decisions.append(DecisionItem(summary: summary, rationale: rationale))
                }
            }
        } else if let singleDecision = lookupValue(in: dict, aliases: decisionAliases) as? String {
            decisions.append(DecisionItem(summary: singleDecision, rationale: nil))
        }

        var actionItems: [ActionItem] = []
        if let rawActions = lookupValue(in: dict, aliases: actionAliases) as? [Any] {
            for item in rawActions {
                if let text = item as? String {
                    actionItems.append(parseActionString(text))
                } else if let obj = item as? [String: Any] {
                    let title = stringValue(from: lookupValue(in: obj, aliases: actionTitleAliases)) ?? ""
                    let owner = stringValue(from: lookupValue(in: obj, aliases: actionOwnerAliases)) ?? ""
                    let due = stringValue(from: lookupValue(in: obj, aliases: actionDueAliases))
                    actionItems.append(ActionItem(title: title, owner: owner, dueDateText: due))
                }
            }
        } else if let singleAction = lookupValue(in: dict, aliases: actionAliases) as? String {
            actionItems.append(parseActionString(singleAction))
        }

        var topics: [TopicSection] = []
        var stringTopics: [String] = []
        if let rawTopics = lookupValue(in: dict, aliases: topicAliases) as? [Any] {
            for item in rawTopics {
                if let text = item as? String {
                    if let clean = sanitizeField(text) {
                        stringTopics.append(clean)
                    }
                } else if let obj = item as? [String: Any] {
                    let title = stringValue(from: lookupValue(in: obj, aliases: topicTitleAliases)) ?? ""
                    let keyPoints = stringArray(from: lookupValue(in: obj, aliases: topicKeyPointAliases))
                    let openQuestions = stringArray(from: lookupValue(in: obj, aliases: topicOpenQuestionAliases))
                    topics.append(TopicSection(title: title, keyPoints: keyPoints, openQuestions: openQuestions))
                }
            }
        }
        if !stringTopics.isEmpty {
            topics.insert(TopicSection(title: "核心议题", keyPoints: stringTopics, openQuestions: []), at: 0)
        }

        if topics.isEmpty {
            let topPoints = stringArray(from: lookupValue(in: dict, aliases: topLevelHighlightsAliases))
            let topQuestions = stringArray(from: lookupValue(in: dict, aliases: topicOpenQuestionAliases))
            if !topPoints.isEmpty || !topQuestions.isEmpty {
                topics.append(TopicSection(title: "核心讨论要点", keyPoints: topPoints, openQuestions: topQuestions))
            }
        }

        return MeetingMinutes(
            suggestedTitle: suggestedTitle,
            oneLineSummary: oneLineSummary,
            decisions: decisions,
            actionItems: actionItems,
            topics: topics,
            tags: tags,
            generatedAt: Date(),
            modelUsed: modelUsed
        )
    }

    private static func parseActionString(_ raw: String) -> ActionItem {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var isCompleted = false
        if text.hasPrefix("[ ]") {
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if text.hasPrefix("[x]") || text.hasPrefix("[X]") {
            isCompleted = true
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }

        var dueDateText: String?
        if let dueRegex = try? NSRegularExpression(pattern: #"\s*📅\s*(.+)$"#),
           let match = dueRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let fullRange = Range(match.range(at: 0), in: text),
           let dateRange = Range(match.range(at: 1), in: text) {
            dueDateText = String(text[dateRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            text.removeSubrange(fullRange)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let parenDueRegex = try? NSRegularExpression(pattern: #"[（(]\s*(?:截止|due)[:：]\s*([^）)]+)[）)]\s*$"#, options: [.caseInsensitive]),
                  let match = parenDueRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let fullRange = Range(match.range(at: 0), in: text),
                  let dateRange = Range(match.range(at: 1), in: text) {
            dueDateText = String(text[dateRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            text.removeSubrange(fullRange)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var owner = "待认领"
        if text.hasPrefix("@") {
            let withoutAt = String(text.dropFirst())
            if let splitRange = withoutAt.range(of: #"[\s:：\-—]+"#, options: .regularExpression) {
                let candidateOwner = String(withoutAt[..<splitRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let remainingTitle = String(withoutAt[splitRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidateOwner.isEmpty && !remainingTitle.isEmpty {
                    owner = candidateOwner
                    text = remainingTitle
                }
            }
        } else if let ownerPrefixRegex = try? NSRegularExpression(pattern: #"^负责人[:：]\s*([^\s:：\-—，,；;]+)(?:[\s:：\-—，,；;]+(.+))?$"#),
                  let match = ownerPrefixRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let ownerRange = Range(match.range(at: 1), in: text) {
            let candidateOwner = String(text[ownerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if match.range(at: 2).location != NSNotFound,
               let titleRange = Range(match.range(at: 2), in: text) {
                let remainingTitle = String(text[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidateOwner.isEmpty && !remainingTitle.isEmpty {
                    owner = candidateOwner
                    text = remainingTitle
                }
            }
        } else if let parenOwnerRegex = try? NSRegularExpression(pattern: #"[（(]\s*负责人[:：]\s*([^）)，,]+)(?:[,，]\s*(?:截止[:：]\s*([^）)]+)))?\s*[）)]\s*$"#),
                  let match = parenOwnerRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let fullRange = Range(match.range(at: 0), in: text),
                  let ownerRange = Range(match.range(at: 1), in: text) {
            owner = String(text[ownerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if dueDateText == nil,
               match.range(at: 2).location != NSNotFound,
               let dateRange = Range(match.range(at: 2), in: text) {
                dueDateText = String(text[dateRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            text.removeSubrange(fullRange)
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return ActionItem(
            title: text,
            owner: owner.isEmpty ? "待认领" : owner,
            dueDateText: dueDateText,
            isCompleted: isCompleted
        )
    }

    private static func stripAllCodeFenceLines(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum MarkdownSectionCategory {
        case title
        case summary
        case decisions
        case actionItems
        case openQuestions
        case tags
        case topic
    }

    private static func classifyMarkdownHeading(_ heading: String) -> MarkdownSectionCategory {
        let lower = heading.lowercased()
        if lower.contains("会议标题") || lower == "标题" || lower == "主题" || lower.contains("suggestedtitle") {
            return .title
        }
        if lower.contains("标签") || lower.contains("关键词") || lower == "tags" {
            return .tags
        }
        if ["结论", "摘要", "总结", "一句话", "summary", "overview", "conclusion"].contains(where: { lower.contains($0) }) {
            return .summary
        }
        if ["决策", "决定", "拍板", "共识", "decision"].contains(where: { lower.contains($0) }) {
            return .decisions
        }
        if ["行动", "待办", "任务", "下一步", "跟进", "action", "todo"].contains(where: { lower.contains($0) }) {
            return .actionItems
        }
        if ["问题", "待确认", "遗留", "争议", "风险", "question"].contains(where: { lower.contains($0) }) {
            return .openQuestions
        }
        return .topic
    }

    private static func parseMarkdownFallback(_ text: String, modelUsed: String) -> MeetingMinutes {
        let plain = stripAllCodeFenceLines(text)
        guard !plain.isEmpty else {
            return MeetingMinutes(
                oneLineSummary: "（模型未返回有效内容）",
                tags: ["meeting"],
                generatedAt: Date(),
                modelUsed: modelUsed
            )
        }

        var sawHeading = false
        var sawBullet = false
        var summaryParagraphs: [String] = []
        var currentHeading: String?
        var orderedHeadings: [String] = []
        var itemsByHeading: [String: [String]] = [:]
        var orphanItems: [String] = []

        for rawLine in plain.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if isPureJSONBracketLine(line) { continue }

            if let parsedHeading = extractMarkdownHeading(line) {
                sawHeading = true
                currentHeading = parsedHeading.title
                if itemsByHeading[parsedHeading.title] == nil {
                    orderedHeadings.append(parsedHeading.title)
                    itemsByHeading[parsedHeading.title] = []
                }
                if let inline = parsedHeading.inlineContent, let cleanInline = sanitizeField(inline) {
                    itemsByHeading[parsedHeading.title, default: []].append(cleanInline)
                }
                continue
            }

            if let bullet = extractMarkdownBullet(line) {
                sawBullet = true
                if let cleanBullet = sanitizeField(bullet) {
                    if let heading = currentHeading {
                        itemsByHeading[heading, default: []].append(cleanBullet)
                    } else {
                        orphanItems.append(cleanBullet)
                    }
                }
                continue
            }

            if let heading = currentHeading {
                itemsByHeading[heading, default: []].append(line)
            } else {
                summaryParagraphs.append(line)
            }
        }

        guard sawHeading || sawBullet else {
            let sentences = splitIntoSentences(plain)
            if sentences.count >= 2 {
                return sanitizeMinutes(
                    MeetingMinutes(
                        oneLineSummary: sentences[0],
                        topics: [TopicSection(title: "核心要点梳理", keyPoints: Array(sentences.dropFirst()), openQuestions: [])],
                        tags: ["meeting"],
                        generatedAt: Date(),
                        modelUsed: modelUsed
                    )
                )
            }
            return sanitizeMinutes(
                MeetingMinutes(
                    oneLineSummary: sentences.first ?? plain,
                    tags: ["meeting"],
                    generatedAt: Date(),
                    modelUsed: modelUsed
                )
            )
        }

        var suggestedTitle: String?
        var summaryParts = summaryParagraphs
        var decisions: [DecisionItem] = []
        var actionItems: [ActionItem] = []
        var topics: [TopicSection] = []
        var tags: [String] = []

        if !orphanItems.isEmpty {
            topics.append(TopicSection(title: "讨论要点", keyPoints: orphanItems, openQuestions: []))
        }

        for heading in orderedHeadings {
            let items = itemsByHeading[heading] ?? []
            guard !items.isEmpty else { continue }
            switch classifyMarkdownHeading(heading) {
            case .title:
                if suggestedTitle == nil {
                    suggestedTitle = items.first
                }
            case .tags:
                for item in items {
                    tags.append(contentsOf: item.components(separatedBy: CharacterSet(charactersIn: ",，、;；")))
                }
            case .summary:
                summaryParts.append(contentsOf: items)
            case .decisions:
                for item in items {
                    decisions.append(DecisionItem(summary: item, rationale: nil))
                }
            case .actionItems:
                for item in items {
                    actionItems.append(parseActionString(item))
                }
            case .openQuestions:
                topics.append(TopicSection(title: heading, keyPoints: [], openQuestions: items))
            case .topic:
                topics.append(TopicSection(title: heading, keyPoints: items, openQuestions: []))
            }
        }

        var summary = summaryParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if summary.isEmpty {
            if let firstDecision = decisions.first?.summary {
                summary = firstDecision
            } else if let firstTopic = topics.first, let firstPoint = firstTopic.keyPoints.first {
                summary = firstPoint
                if firstTopic.keyPoints.count == 1 && firstTopic.openQuestions.isEmpty {
                    topics.removeFirst()
                } else {
                    topics[0].keyPoints.removeFirst()
                }
            } else if let firstAction = actionItems.first?.title {
                summary = firstAction
            }
        }

        return sanitizeMinutes(
            MeetingMinutes(
                suggestedTitle: suggestedTitle,
                oneLineSummary: summary.isEmpty ? plain : summary,
                decisions: decisions,
                actionItems: actionItems,
                topics: topics,
                tags: tags.isEmpty ? ["meeting"] : tags,
                generatedAt: Date(),
                modelUsed: modelUsed
            )
        )
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        var normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        // 在中文句末标点或非版本号英文句号后插入换行以便切分
        normalized = normalized.replacingOccurrences(of: #"([。！？；;])"#, with: "$1\n", options: .regularExpression)
        normalized = normalized.replacingOccurrences(of: #"(?<!\d)\.(?=\s|$)"#, with: ".\n", options: .regularExpression)
        return normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "；;"))) }
            .compactMap { sanitizeField($0) }
    }

    private static func extractMarkdownHeading(_ line: String) -> (title: String, inlineContent: String?)? {
        // 1. 标准 Markdown # 标题
        if line.hasPrefix("#") {
            let stripped = line.drop(while: { $0 == "#" })
            if stripped.first?.isWhitespace == true {
                let raw = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
                let clean = raw.replacingOccurrences(of: #"\*\*"#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? nil : (clean, nil)
            }
        }

        // 2. 【标题】或 【标题】正文
        if let bracketRegex = try? NSRegularExpression(pattern: #"^【([^】]{1,28})】(?:\s*[:：]?\s*(.+))?$"#),
           let match = bracketRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let titleRange = Range(match.range(at: 1), in: line) {
            let title = String(line[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            var inline: String?
            if match.range(at: 2).location != NSNotFound, let contentRange = Range(match.range(at: 2), in: line) {
                inline = String(line[contentRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return title.isEmpty ? nil : (title, inline)
        }

        // 3. **标题** / **标题**：正文
        if let boldRegex = try? NSRegularExpression(pattern: #"^\*\*([^*]{1,30}?)\*\*(?:\s*[:：]\s*(.*))?$"#),
           let match = boldRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let titleRange = Range(match.range(at: 1), in: line) {
            let rawTitle = String(line[titleRange])
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":：")))
            var inline: String?
            if match.range(at: 2).location != NSNotFound, let contentRange = Range(match.range(at: 2), in: line) {
                let candidateInline = String(line[contentRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidateInline.isEmpty {
                    inline = candidateInline
                }
            }
            if !rawTitle.isEmpty {
                if inline == nil && !rawTitle.contains("。") {
                    return (rawTitle, nil)
                }
                if classifyMarkdownHeading(rawTitle) != .topic {
                    return (rawTitle, inline)
                }
            }
        }

        // 4. 中文数字/阿拉伯数字章节标题：一、核心结论 / 1. 核心决策 / 1. **核心决策**
        if let numRegex = try? NSRegularExpression(pattern: #"^(?:[一二三四五六七八九十]+[、.]|\d+[.、])\s*(.+)$"#),
           let match = numRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let bodyRange = Range(match.range(at: 1), in: line) {
            let body = String(line[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let isChineseNum = line.range(of: #"^[一二三四五六七八九十]+[、.]"#, options: .regularExpression) != nil
            let cleanBody = body.replacingOccurrences(of: #"\*\*"#, with: "")
            let parts = cleanBody.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: { $0 == "：" || $0 == ":" })
            let headPart = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let tailPart = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : nil
            let looksLikeSemanticHeading = classifyMarkdownHeading(headPart) != .topic || body.hasPrefix("**") || isChineseNum
            if !headPart.isEmpty && headPart.count <= 28 && looksLikeSemanticHeading && !headPart.contains("。") {
                return (headPart, (tailPart?.isEmpty == false) ? tailPart : nil)
            }
        }

        // 5. 纯文本语义冒号标题：核心决策： / 一句话结论：xxx
        if let colonRegex = try? NSRegularExpression(pattern: #"^([^\s:：]{2,18})[:：]\s*(.*)$"#),
           let match = colonRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let titleRange = Range(match.range(at: 1), in: line) {
            let candidateTitle = String(line[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidateTitle.contains("\""),
               !candidateTitle.contains("{"),
               !candidateTitle.contains("}"),
               !candidateTitle.contains("["),
               !candidateTitle.contains("]"),
               classifyMarkdownHeading(candidateTitle) != .topic {
                var inline: String?
                if match.range(at: 2).location != NSNotFound, let contentRange = Range(match.range(at: 2), in: line) {
                    let candidateInline = String(line[contentRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidateInline.isEmpty {
                        inline = candidateInline
                    }
                }
                return (candidateTitle, inline)
            }
        }

        return nil
    }

    private static func extractMarkdownBullet(_ line: String) -> String? {
        let prefixes = ["- ", "* ", "• "]
        for prefix in prefixes where line.hasPrefix(prefix) {
            let item = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return item.isEmpty ? nil : item
        }
        if let match = line.range(of: #"^\d+[.、]\s+"#, options: .regularExpression) {
            let item = String(line[match.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return item.isEmpty ? nil : item
        }
        return nil
    }

    public static func parseToolProposals(from reply: String) -> (cleanReply: String, proposals: [AgentToolProposal]) {
        guard let regex = try? NSRegularExpression(pattern: #"```json\s*([\s\S]*?)```"#),
              let match = regex.firstMatch(in: reply, range: NSRange(reply.startIndex..., in: reply)),
              let jsonRange = Range(match.range(at: 1), in: reply),
              let fullRange = Range(match.range(at: 0), in: reply) else {
            return (stripThinkingAndCodeFence(reply), [])
        }

        struct RawProposal: Decodable {
            let kind: String
            let title: String
            let detail: String?
            let dueDateISO: String?
        }
        struct Wrapper: Decodable {
            let proposals: [RawProposal]?
        }

        let jsonStr = String(reply[jsonRange])
        var parsedProposals: [AgentToolProposal] = []
        if let data = jsonStr.data(using: .utf8),
           let wrapper = try? JSONDecoder().decode(Wrapper.self, from: data) {
            for item in wrapper.proposals ?? [] {
                if let kind = AgentToolProposalKind(rawValue: item.kind) {
                    parsedProposals.append(
                        AgentToolProposal(
                            kind: kind,
                            title: item.title,
                            detail: item.detail ?? "",
                            dueDateISO: item.dueDateISO
                        )
                    )
                }
            }
        }

        var stripped = reply
        stripped.removeSubrange(fullRange)
        return (stripThinkingAndCodeFence(stripped), parsedProposals)
    }
}
