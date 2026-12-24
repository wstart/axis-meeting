import Foundation

public struct AgentProgress: Sendable {
    public let stage: String
    public let streamingPreview: String

    public init(stage: String, streamingPreview: String = "") {
        self.stage = stage
        self.streamingPreview = streamingPreview
    }
}

/// 离线会议 Agent 编排器：
/// 1. 自动识别上下文窗口，超长会议按 Map-Reduce 分块汇总
/// 2. 自动从本地 SQLite 检索相关历史会议（RAG）并注入关联标题
/// 3. 自动将 Action Items 转化为「待确认的原生工具提案」，避免端侧模型误写日历/提醒事项
/// 4. 支持针对当前会议 + 历史会议库进行多轮对话问答
private final class StreamingBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""

    func append(_ chunk: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        text += chunk
        return text
    }
}

public actor MeetingAgentOrchestrator {
    public static let singlePassMaxChars: Int = 4_200

    private let store: MeetingStore
    private let toolExecutor: NativeAgentToolExecutor

    public init(store: MeetingStore, toolExecutor: NativeAgentToolExecutor = NativeAgentToolExecutor()) {
        self.store = store
        self.toolExecutor = toolExecutor
    }

    public func generateMinutes(
        for record: MeetingRecord,
        template: MarkdownTemplateStyle,
        engine: any LLMEngine,
        onProgress: (@Sendable (AgentProgress) -> Void)? = nil
    ) async throws -> (minutes: MeetingMinutes, newProposals: [AgentToolProposal]) {
        let result = try await generateMinutesWithParts(
            for: record,
            template: template,
            engine: engine,
            onProgress: onProgress
        )
        return (result.minutes, result.newProposals)
    }

    public func generateMinutesWithParts(
        for record: MeetingRecord,
        template: MarkdownTemplateStyle,
        engine: any LLMEngine,
        onProgress: (@Sendable (AgentProgress) -> Void)? = nil
    ) async throws -> (minutes: MeetingMinutes, newProposals: [AgentToolProposal], updatedParts: [RecordingSegmentPart]) {
        try Task.checkCancellation()

        var updatedParts = record.effectiveRecordingParts
        let fullTranscript = record.plainTranscriptText
        let trimmedNotes = record.userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !trimmedNotes.isEmpty else {
            return (
                MeetingMinutes(
                    oneLineSummary: "暂无有效逐字稿内容。",
                    modelUsed: engine.displayName
                ),
                [],
                updatedParts
            )
        }

        // 1. 检索历史相关会议（RAG）
        onProgress?(AgentProgress(stage: "检索本地历史会议上下文..."))
        let relatedHits = (try? await store.search(query: record.title, limit: 4)) ?? []
        try Task.checkCancellation()

        let filteredRelated = relatedHits.filter { $0.id != record.id }
        let relatedContext: String? = filteredRelated.isEmpty ? nil : filteredRelated
            .map { "-《\($0.title)》：\($0.snippet)" }
            .joined(separator: "\n")

        // 2. 判断是否需要按「录音分段」或字符预算执行 Map-Reduce
        let effectiveInput: String
        let maxChars = max(1800, engine.contextWindowChars)
        let singlePassLimit = min(maxChars, Self.singlePassMaxChars)
        if updatedParts.count >= 2 || fullTranscript.count > singlePassLimit {
            if updatedParts.count >= 2 {
                var partSummaries: [String] = []
                for idx in updatedParts.indices {
                    try Task.checkCancellation()
                    let part = updatedParts[idx]
                    let partTranscript = record.plainTranscriptText(for: part)
                    guard !partTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        continue
                    }

                    onProgress?(AgentProgress(
                        stage: "正在提炼录音分段 \(idx + 1)/\(updatedParts.count) (\(part.formattedTimeRange))..."
                    ))

                    let cleanPartSummary: String
                    if partTranscript.count > maxChars {
                        let subChunks = Self.splitTranscript(partTranscript, maxChunkChars: maxChars)
                        var subSummaries: [String] = []
                        for (subIdx, chunk) in subChunks.enumerated() {
                            try Task.checkCancellation()
                            let chunkReply = try await engine.generate(
                                request: LLMGenerationRequest(
                                    systemPrompt: MeetingPromptBuilder.chunkSummarySystemPrompt(),
                                    userPrompt: "录音分段 \(part.index)/\(updatedParts.count)（\(part.formattedTimeRange)）第 \(subIdx + 1)/\(subChunks.count) 块：\n\(chunk)",
                                    maxTokens: 1400,
                                    temperature: 0.15
                                ),
                                onToken: nil
                            )
                            try Task.checkCancellation()
                            subSummaries.append(MeetingPromptBuilder.stripThinkingAndCodeFence(chunkReply))
                        }
                        cleanPartSummary = subSummaries.joined(separator: "\n")
                    } else {
                        let partReply = try await engine.generate(
                            request: LLMGenerationRequest(
                                systemPrompt: MeetingPromptBuilder.chunkSummarySystemPrompt(),
                                userPrompt: "录音分段 \(part.index)/\(updatedParts.count)（\(part.formattedTimeRange)）：\n\(partTranscript)",
                                maxTokens: 1400,
                                temperature: 0.15
                            ),
                            onToken: nil
                        )
                        try Task.checkCancellation()
                        cleanPartSummary = MeetingPromptBuilder.stripThinkingAndCodeFence(partReply)
                    }

                    updatedParts[idx].segmentSummary = cleanPartSummary
                    partSummaries.append("【录音分段 \(part.index)（\(part.formattedTimeRange)）】\n\(cleanPartSummary)")
                }
                effectiveInput = partSummaries.isEmpty ? fullTranscript : partSummaries.joined(separator: "\n\n")
            } else {
                let chunks = Self.splitTranscript(fullTranscript, maxChunkChars: singlePassLimit)
                var summaries: [String] = []
                for (idx, chunk) in chunks.enumerated() {
                    try Task.checkCancellation()
                    onProgress?(AgentProgress(stage: "长会议分块压缩 (\(idx + 1)/\(chunks.count))..."))
                    let chunkReply = try await engine.generate(
                        request: LLMGenerationRequest(
                            systemPrompt: MeetingPromptBuilder.chunkSummarySystemPrompt(),
                            userPrompt: "第 \(idx + 1)/\(chunks.count) 段会议记录：\n\(chunk)",
                            maxTokens: 1200,
                            temperature: 0.15
                        ),
                        onToken: nil
                    )
                    try Task.checkCancellation()
                    summaries.append("【第 \(idx + 1) 段摘要】\n\(MeetingPromptBuilder.stripThinkingAndCodeFence(chunkReply))")
                }
                effectiveInput = summaries.joined(separator: "\n\n")
            }
        } else {
            effectiveInput = fullTranscript
        }

        // 3. Reduce / 主体结构化纪要生成
        try Task.checkCancellation()
        onProgress?(AgentProgress(stage: "正在由 \(engine.displayName) 生成结构化纪要..."))
        let systemPrompt = MeetingPromptBuilder.minutesSystemPrompt(template: template)
        let userPrompt = MeetingPromptBuilder.minutesUserPrompt(
            title: record.title,
            transcript: effectiveInput,
            relatedContext: relatedContext,
            userNotes: record.userNotes,
            bookmarks: record.bookmarks
        )

        let streamBuffer = StreamingBuffer()
        let generated = try await engine.generate(
            request: LLMGenerationRequest(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                maxTokens: 6144,
                temperature: 0.2
            ),
            onToken: { token in
                let snapshot = streamBuffer.append(token)
                onProgress?(AgentProgress(stage: "正在生成结构化纪要...", streamingPreview: snapshot))
            }
        )
        try Task.checkCancellation()

        var minutes = MeetingPromptBuilder.parseMinutesJSON(generated, modelUsed: engine.displayName)
        minutes.relatedMeetingTitles = filteredRelated.map(\.title)

        // 4. 自动把行动项转为「待审批工具提案」
        let proposals = minutes.actionItems.map { item in
            let owner = record.resolvedSpeakerName(for: item.owner)
            return AgentToolProposal(
                kind: .createReminder,
                title: "[\(owner)] \(item.title)",
                detail: "来源会议：\(record.title)",
                dueDateISO: item.dueDateText
            )
        }

        return (minutes, proposals, updatedParts)
    }

    public func askAgent(
        question: String,
        record: MeetingRecord,
        engine: any LLMEngine,
        onToken: (@Sendable (String) -> Void)? = nil
    ) async throws -> (reply: String, proposals: [AgentToolProposal]) {
        try Task.checkCancellation()

        // 检索跨会议上下文
        let hits = (try? await store.search(query: question, limit: 5)) ?? []
        try Task.checkCancellation()

        let crossMeetingBlock = hits
            .filter { $0.id != record.id }
            .map { "- 历史会议《\($0.title)》：\($0.snippet)" }
            .joined(separator: "\n")

        let maxTranscriptChars = max(1600, engine.contextWindowChars - 1200)
        let fullTranscript = record.plainTranscriptText
        let parts = record.effectiveRecordingParts
        let partsOverview = Self.buildPartSummariesOverview(from: parts)
        let transcriptSlice: String
        if fullTranscript.count > maxTranscriptChars || (parts.count >= 2 && fullTranscript.count > maxTranscriptChars) {
            if parts.count >= 2 {
                transcriptSlice = Self.selectRelevantTranscriptSlice(
                    question: question,
                    record: record,
                    parts: parts,
                    budget: maxTranscriptChars
                )
            } else {
                transcriptSlice = String(fullTranscript.prefix(maxTranscriptChars))
            }
        } else {
            transcriptSlice = fullTranscript
        }

        var contextParts: [String] = [
            "【当前会议】\(record.title)",
            "【一句话结论】\(record.minutes?.oneLineSummary ?? "暂未生成")"
        ]
        if !partsOverview.isEmpty && fullTranscript.count > maxTranscriptChars {
            contextParts.append("【全会议录音分段概览】\n\(partsOverview)")
        }
        if let items = record.minutes?.actionItems, !items.isEmpty {
            let list = items.map { "- @\(record.resolvedSpeakerName(for: $0.owner)): \($0.title)" }.joined(separator: "\n")
            contextParts.append("【行动项】\n\(list)")
        }
        let trimmedNotes = record.userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNotes.isEmpty {
            contextParts.append("【会中随手记】\n\(trimmedNotes)")
        }
        if !record.bookmarks.isEmpty {
            let bmLines = record.bookmarks
                .sorted { $0.timestamp < $1.timestamp }
                .map { "- [\($0.formattedTimestamp)] \($0.label)" }
                .joined(separator: "\n")
            contextParts.append("【重点打点】\n\(bmLines)")
        }
        if !transcriptSlice.isEmpty {
            contextParts.append("【当前会议逐字稿片段】\n\(transcriptSlice)")
        }
        if !crossMeetingBlock.isEmpty {
            contextParts.append("【检索到的相关历史会议】\n\(crossMeetingBlock)")
        }
        contextParts.append("【用户问题】\n\(question)")

        try Task.checkCancellation()
        let raw = try await engine.generate(
            request: LLMGenerationRequest(
                systemPrompt: MeetingPromptBuilder.agentQASystemPrompt(),
                userPrompt: contextParts.joined(separator: "\n\n"),
                maxTokens: 1200,
                temperature: 0.25
            ),
            onToken: onToken
        )
        try Task.checkCancellation()

        let parsed = MeetingPromptBuilder.parseToolProposals(from: raw)
        return (reply: parsed.cleanReply, proposals: parsed.proposals)
    }

    public func approveAndExecute(
        proposal: AgentToolProposal,
        record: MeetingRecord,
        settings: AppSettings
    ) async -> AgentToolProposal {
        var updated = proposal
        do {
            let msg = try await toolExecutor.execute(proposal: proposal, record: record, settings: settings)
            updated.status = .approved
            updated.resultMessage = msg
        } catch {
            updated.status = .failed
            updated.resultMessage = error.localizedDescription
        }
        return updated
    }

    public static func splitTranscript(_ text: String, maxChunkChars: Int) -> [String] {
        guard text.count > maxChunkChars, maxChunkChars > 200 else {
            return [text]
        }
        let lines = text.components(separatedBy: .newlines)
        var chunks: [String] = []
        var current = ""

        for line in lines {
            if !current.isEmpty && (current.count + line.count + 1) > maxChunkChars {
                chunks.append(current)
                current = line
            } else {
                current = current.isEmpty ? line : (current + "\n" + line)
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    private static func buildPartSummariesOverview(from parts: [RecordingSegmentPart]) -> String {
        parts.compactMap { part -> String? in
            guard let summary = part.segmentSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !summary.isEmpty else {
                return nil
            }
            return "- 录音分段 \(part.index)（\(part.formattedTimeRange)）：\(summary)"
        }
        .joined(separator: "\n")
    }

    private static func selectRelevantTranscriptSlice(
        question: String,
        record: MeetingRecord,
        parts: [RecordingSegmentPart],
        budget: Int
    ) -> String {
        let terms = extractSearchTerms(from: question)
        let scored = parts.map { part -> (part: RecordingSegmentPart, text: String, score: Int) in
            let text = record.plainTranscriptText(for: part)
            let searchable = (text + "\n" + (part.segmentSummary ?? "")).lowercased()
            var score = 0
            for term in terms where searchable.contains(term) {
                score += term.count >= 3 ? 3 : 2
            }
            return (part, text, score)
        }
        .sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.part.index < rhs.part.index
        }

        var selected: [(part: RecordingSegmentPart, text: String)] = []
        var usedChars = 0
        for item in scored {
            guard !item.text.isEmpty else { continue }
            let header = "【录音分段 \(item.part.index)（\(item.part.formattedTimeRange)）】\n"
            let blockCost = header.count + item.text.count + 2
            if selected.isEmpty && blockCost > budget {
                let allowedTextChars = max(200, budget - header.count)
                selected.append((item.part, String(item.text.prefix(allowedTextChars))))
                break
            }
            if usedChars + blockCost <= budget {
                selected.append((item.part, item.text))
                usedChars += blockCost
            }
        }

        return selected
            .sorted { $0.part.index < $1.part.index }
            .map { "【录音分段 \($0.part.index)（\($0.part.formattedTimeRange)）】\n\($0.text)" }
            .joined(separator: "\n\n")
    }

    private static func extractSearchTerms(from query: String) -> [String] {
        let lower = query.lowercased()
        let rawTokens = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        var terms = Set<String>()
        for token in rawTokens {
            if token.count >= 2 {
                terms.insert(token)
            }
            let scalars = Array(token)
            if scalars.count >= 2 {
                for i in 0..<(scalars.count - 1) {
                    let pair = String(scalars[i...i + 1])
                    if pair.unicodeScalars.contains(where: { $0.value >= 0x4E00 && $0.value <= 0x9FFF }) {
                        terms.insert(pair)
                    }
                }
            }
        }
        return Array(terms)
    }
}
