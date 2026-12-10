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
        5. 只输出合法的 JSON 对象，不要包含额外解释文字，字段结构如下：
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

    /// 剥离 Qwen3/DeepSeek 风格 `<think>...</think>` 块并提取 JSON 主体
    public static func stripThinkingAndCodeFence(_ raw: String) -> String {
        var text = raw.replacingOccurrences(
            of: #"<think>[\s\S]*?</think>"#,
            with: "",
            options: .regularExpression
        )
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: .newlines)
            if lines.count >= 2 {
                let droppedFirst = lines.dropFirst()
                let droppedLast = droppedFirst.last?.trimmingCharacters(in: .whitespaces) == "```"
                    ? droppedFirst.dropLast()
                    : droppedFirst[...]
                text = droppedLast.joined(separator: "\n")
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// 过滤空字符串、常见无效占位词及模板示例词
    public static func sanitizeField(
        _ value: String?,
        invalidPlaceholders: Set<String> = []
    ) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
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

    public static func parseMinutesJSON(_ raw: String, modelUsed: String) -> MeetingMinutes {
        let cleaned = stripThinkingAndCodeFence(raw)

        struct RawDecision: Decodable {
            let summary: String?
            let rationale: String?
        }
        struct RawAction: Decodable {
            let title: String?
            let owner: String?
            let dueDateText: String?
        }
        struct RawTopic: Decodable {
            let title: String?
            let keyPoints: [String?]?
            let openQuestions: [String?]?
        }
        struct RawMinutes: Decodable {
            let suggestedTitle: String?
            let oneLineSummary: String?
            let tags: [String?]?
            let decisions: [RawDecision?]?
            let actionItems: [RawAction?]?
            let topics: [RawTopic?]?

            var hasAnyMinutesKey: Bool {
                suggestedTitle != nil
                    || oneLineSummary != nil
                    || tags != nil
                    || decisions != nil
                    || actionItems != nil
                    || topics != nil
            }
        }

        var jsonCandidates: [String] = []
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            jsonCandidates.append(String(cleaned[firstBrace...lastBrace]))
        }
        if let fenceRegex = try? NSRegularExpression(pattern: #"```(?:json)?\s*([\s\S]*?)```"#),
           let match = fenceRegex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
           let range = Range(match.range(at: 1), in: cleaned) {
            let fenced = String(cleaned[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !fenced.isEmpty {
                jsonCandidates.append(fenced)
            }
        }

        for candidate in jsonCandidates {
            let normalizedJSON = candidate.replacingOccurrences(
                of: #",\s*([}\]])"#,
                with: "$1",
                options: .regularExpression
            )
            if let data = normalizedJSON.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(RawMinutes.self, from: data),
               parsed.hasAnyMinutesKey {
                let rawMinutes = MeetingMinutes(
                    suggestedTitle: parsed.suggestedTitle,
                    oneLineSummary: parsed.oneLineSummary ?? "",
                    decisions: (parsed.decisions ?? []).compactMap { item in
                        guard let item else { return nil }
                        return DecisionItem(summary: item.summary ?? "", rationale: item.rationale)
                    },
                    actionItems: (parsed.actionItems ?? []).compactMap { item in
                        guard let item else { return nil }
                        return ActionItem(
                            title: item.title ?? "",
                            owner: item.owner ?? "",
                            dueDateText: item.dueDateText
                        )
                    },
                    topics: (parsed.topics ?? []).compactMap { topic in
                        guard let topic else { return nil }
                        return TopicSection(
                            title: topic.title ?? "",
                            keyPoints: (topic.keyPoints ?? []).compactMap { $0 },
                            openQuestions: (topic.openQuestions ?? []).compactMap { $0 }
                        )
                    },
                    tags: (parsed.tags ?? []).compactMap { $0 },
                    generatedAt: Date(),
                    modelUsed: modelUsed
                )
                return sanitizeMinutes(rawMinutes)
            }
        }

        return parseMarkdownFallback(cleaned, modelUsed: modelUsed)
    }

    private static func stripAllCodeFenceLines(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

            if let heading = extractMarkdownHeading(line) {
                sawHeading = true
                currentHeading = heading
                if itemsByHeading[heading] == nil {
                    orderedHeadings.append(heading)
                    itemsByHeading[heading] = []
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

            if summaryParagraphs.isEmpty && orphanItems.isEmpty && itemsByHeading.values.allSatisfy({ $0.isEmpty }) {
                summaryParagraphs.append(line)
            } else if let heading = currentHeading {
                itemsByHeading[heading, default: []].append(line)
            } else {
                summaryParagraphs.append(line)
            }
        }

        guard sawHeading || sawBullet else {
            return MeetingMinutes(
                oneLineSummary: plain,
                tags: ["meeting"],
                generatedAt: Date(),
                modelUsed: modelUsed
            )
        }

        var topics: [TopicSection] = orderedHeadings.compactMap { heading in
            let items = itemsByHeading[heading] ?? []
            guard !items.isEmpty else { return nil }
            return TopicSection(title: heading, keyPoints: items, openQuestions: [])
        }
        if !orphanItems.isEmpty {
            topics.insert(TopicSection(title: "讨论要点", keyPoints: orphanItems, openQuestions: []), at: 0)
        }

        var summary = summaryParagraphs.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if summary.isEmpty, let firstTopic = topics.first, let firstPoint = firstTopic.keyPoints.first {
            summary = firstPoint
            if firstTopic.keyPoints.count == 1 && firstTopic.openQuestions.isEmpty {
                topics.removeFirst()
            } else {
                topics[0].keyPoints.removeFirst()
            }
        }

        return sanitizeMinutes(
            MeetingMinutes(
                oneLineSummary: summary.isEmpty ? plain : summary,
                topics: topics,
                tags: ["meeting"],
                generatedAt: Date(),
                modelUsed: modelUsed
            )
        )
    }

    private static func extractMarkdownHeading(_ line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        let stripped = line.drop(while: { $0 == "#" })
        guard stripped.first?.isWhitespace == true else { return nil }
        let title = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
        return title.isEmpty ? nil : title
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
