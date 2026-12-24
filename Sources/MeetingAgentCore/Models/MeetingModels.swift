import Foundation

// MARK: - Speaker & Transcript

public enum AudioTrackSource: String, Codable, Sendable, CaseIterable {
    case microphone = "mic"
    case systemAudio = "system"
    case importedFile = "file"

    public var displayName: String {
        switch self {
        case .microphone: return "我 (麦克风)"
        case .systemAudio: return "对方 (系统音频)"
        case .importedFile: return "导入音频"
        }
    }
}

public struct TranscriptSegment: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var speakerID: String
    public var text: String
    public var source: AudioTrackSource
    public var confidence: Double?
    public var isStarred: Bool

    public init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        speakerID: String,
        text: String,
        source: AudioTrackSource,
        confidence: Double? = nil,
        isStarred: Bool = false
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.speakerID = speakerID
        self.text = text
        self.source = source
        self.confidence = confidence
        self.isStarred = isStarred
    }

    private enum CodingKeys: String, CodingKey {
        case id, startTime, endTime, speakerID, text, source, confidence, isStarred
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startTime = try c.decode(TimeInterval.self, forKey: .startTime)
        endTime = try c.decode(TimeInterval.self, forKey: .endTime)
        speakerID = try c.decode(String.self, forKey: .speakerID)
        text = try c.decode(String.self, forKey: .text)
        source = try c.decodeIfPresent(AudioTrackSource.self, forKey: .source) ?? .importedFile
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        isStarred = try c.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
    }

    public var formattedTimestamp: String {
        Self.formatTime(startTime)
    }

    public static func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Bookmarks (会中关键时刻打点)

public struct MeetingBookmark: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var timestamp: TimeInterval
    public var label: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        timestamp: TimeInterval,
        label: String = "重点标记",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.timestamp = timestamp
        self.label = label
        self.createdAt = createdAt
    }

    public var formattedTimestamp: String {
        TranscriptSegment.formatTime(timestamp)
    }
}

// MARK: - Structured Minutes & Action Items

public struct DecisionItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var summary: String
    public var rationale: String?

    public init(id: UUID = UUID(), summary: String, rationale: String? = nil) {
        self.id = id
        self.summary = summary
        self.rationale = rationale
    }

    private enum CodingKeys: String, CodingKey {
        case id, summary, rationale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        rationale = try c.decodeIfPresent(String.self, forKey: .rationale)
    }
}

public struct ActionItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var owner: String
    public var dueDateText: String?
    public var isCompleted: Bool
    public var exportedToReminders: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        owner: String,
        dueDateText: String? = nil,
        isCompleted: Bool = false,
        exportedToReminders: Bool = false
    ) {
        self.id = id
        self.title = title
        self.owner = owner
        self.dueDateText = dueDateText
        self.isCompleted = isCompleted
        self.exportedToReminders = exportedToReminders
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, owner, dueDateText, isCompleted, exportedToReminders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        owner = try c.decodeIfPresent(String.self, forKey: .owner) ?? "待认领"
        dueDateText = try c.decodeIfPresent(String.self, forKey: .dueDateText)
        isCompleted = try c.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        exportedToReminders = try c.decodeIfPresent(Bool.self, forKey: .exportedToReminders) ?? false
    }
}

public struct TopicSection: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var keyPoints: [String]
    public var openQuestions: [String]

    public init(
        id: UUID = UUID(),
        title: String,
        keyPoints: [String] = [],
        openQuestions: [String] = []
    ) {
        self.id = id
        self.title = title
        self.keyPoints = keyPoints
        self.openQuestions = openQuestions
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, keyPoints, openQuestions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        keyPoints = (try c.decodeIfPresent([String?].self, forKey: .keyPoints))?.compactMap { $0 } ?? []
        openQuestions = (try c.decodeIfPresent([String?].self, forKey: .openQuestions))?.compactMap { $0 } ?? []
    }
}

public struct MeetingMinutes: Codable, Sendable, Equatable {
    public var suggestedTitle: String?
    public var oneLineSummary: String
    public var decisions: [DecisionItem]
    public var actionItems: [ActionItem]
    public var topics: [TopicSection]
    public var tags: [String]
    public var relatedMeetingTitles: [String]
    public var generatedAt: Date
    public var modelUsed: String

    public init(
        suggestedTitle: String? = nil,
        oneLineSummary: String = "",
        decisions: [DecisionItem] = [],
        actionItems: [ActionItem] = [],
        topics: [TopicSection] = [],
        tags: [String] = ["meeting"],
        relatedMeetingTitles: [String] = [],
        generatedAt: Date = Date(),
        modelUsed: String = ""
    ) {
        self.suggestedTitle = suggestedTitle
        self.oneLineSummary = oneLineSummary
        self.decisions = decisions
        self.actionItems = actionItems
        self.topics = topics
        self.tags = tags
        self.relatedMeetingTitles = relatedMeetingTitles
        self.generatedAt = generatedAt
        self.modelUsed = modelUsed
    }

    private enum CodingKeys: String, CodingKey {
        case suggestedTitle, oneLineSummary, decisions, actionItems, topics
        case tags, relatedMeetingTitles, generatedAt, modelUsed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        suggestedTitle = try c.decodeIfPresent(String.self, forKey: .suggestedTitle)
        oneLineSummary = try c.decodeIfPresent(String.self, forKey: .oneLineSummary) ?? ""
        decisions = try c.decodeIfPresent([DecisionItem].self, forKey: .decisions) ?? []
        actionItems = try c.decodeIfPresent([ActionItem].self, forKey: .actionItems) ?? []
        topics = try c.decodeIfPresent([TopicSection].self, forKey: .topics) ?? []
        tags = (try c.decodeIfPresent([String?].self, forKey: .tags))?.compactMap { $0 } ?? ["meeting"]
        relatedMeetingTitles = (try c.decodeIfPresent([String?].self, forKey: .relatedMeetingTitles))?.compactMap { $0 } ?? []
        generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
        modelUsed = try c.decodeIfPresent(String.self, forKey: .modelUsed) ?? ""
        self = self.normalizedLatestFormat()
    }

    /// 历史纪要自愈与最新格式标准化：还原错塞进 `oneLineSummary` 的未解析 JSON 或大段 Markdown/长文本，并清洗所有占位废词
    public func normalizedLatestFormat() -> MeetingMinutes {
        var candidate = self
        let trimmedSummary = oneLineSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedSummary = MeetingPromptBuilder.stripThinkingAndCodeFence(trimmedSummary)

        let embeddedJSONKeys = [
            "\"oneLineSummary\"", "\"one_line_summary\"", "\"summary\"",
            "\"decisions\"", "\"actionItems\"", "\"action_items\"",
            "\"topics\"", "\"suggestedTitle\"", "\"suggested_title\"", "\"tags\""
        ]
        let hasJSONBraces = (trimmedSummary.contains("{") && trimmedSummary.contains("}"))
            || (strippedSummary.contains("{") && strippedSummary.contains("}"))
        let looksLikeEmbeddedJSON = hasJSONBraces && embeddedJSONKeys.contains {
            trimmedSummary.contains($0) || strippedSummary.contains($0)
        }

        let markdownMarkers = ["\n#", "\n- ", "\n* ", "\n1.", "\n• ", "**", "【"]
        let startsWithMarkdown = trimmedSummary.hasPrefix("# ")
            || trimmedSummary.hasPrefix("- ")
            || trimmedSummary.hasPrefix("* ")
            || trimmedSummary.hasPrefix("• ")
            || trimmedSummary.range(of: #"^\d+[.、]\s+"#, options: .regularExpression) != nil
        let looksLikeStructuredOrLongText = startsWithMarkdown
            || markdownMarkers.contains(where: { trimmedSummary.contains($0) })
            || trimmedSummary.count > 140

        if decisions.isEmpty && actionItems.isEmpty && topics.isEmpty && (looksLikeEmbeddedJSON || looksLikeStructuredOrLongText) {
            let reparsed = MeetingPromptBuilder.parseMinutesJSON(trimmedSummary, modelUsed: modelUsed)
            let mergedTags = (reparsed.tags == ["meeting"] && tags != ["meeting"] && !tags.isEmpty) ? tags : reparsed.tags
            candidate = MeetingMinutes(
                suggestedTitle: reparsed.suggestedTitle ?? suggestedTitle,
                oneLineSummary: reparsed.oneLineSummary,
                decisions: reparsed.decisions,
                actionItems: reparsed.actionItems,
                topics: reparsed.topics,
                tags: mergedTags,
                relatedMeetingTitles: relatedMeetingTitles,
                generatedAt: generatedAt,
                modelUsed: modelUsed
            )
        }

        return MeetingPromptBuilder.sanitizeMinutes(candidate)
    }
}

// MARK: - Agent Chat & Pending Tool Proposals

public enum AgentRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

public struct AgentChatMessage: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var role: AgentRole
    public var content: String
    public var createdAt: Date

    public init(id: UUID = UUID(), role: AgentRole, content: String, createdAt: Date = Date()) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
    }
}

public enum AgentToolProposalKind: String, Codable, Sendable {
    case createReminder
    case createCalendarEvent
    case exportMarkdown
}

public enum ProposalStatus: String, Codable, Sendable {
    case pending
    case approved
    case rejected
    case failed
}

public struct AgentToolProposal: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var kind: AgentToolProposalKind
    public var title: String
    public var detail: String
    public var dueDateISO: String?
    public var status: ProposalStatus
    public var resultMessage: String?

    public init(
        id: UUID = UUID(),
        kind: AgentToolProposalKind,
        title: String,
        detail: String,
        dueDateISO: String? = nil,
        status: ProposalStatus = .pending,
        resultMessage: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.dueDateISO = dueDateISO
        self.status = status
        self.resultMessage = resultMessage
    }
}

// MARK: - Meeting Record

public struct MeetingRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var duration: TimeInterval
    public var audioFilePath: String?
    public var segments: [TranscriptSegment]
    public var speakerAliases: [String: String]
    public var userNotes: String
    public var bookmarks: [MeetingBookmark]
    public var minutes: MeetingMinutes?
    public var chatHistory: [AgentChatMessage]
    public var toolProposals: [AgentToolProposal]
    public var lastExportedMarkdownPath: String?
    public var customMarkdownOverride: String?

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        duration: TimeInterval = 0,
        audioFilePath: String? = nil,
        segments: [TranscriptSegment] = [],
        speakerAliases: [String: String] = ["ME": "我"],
        userNotes: String = "",
        bookmarks: [MeetingBookmark] = [],
        minutes: MeetingMinutes? = nil,
        chatHistory: [AgentChatMessage] = [],
        toolProposals: [AgentToolProposal] = [],
        lastExportedMarkdownPath: String? = nil,
        customMarkdownOverride: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.duration = duration
        self.audioFilePath = audioFilePath
        self.segments = segments
        self.speakerAliases = speakerAliases
        self.userNotes = userNotes
        self.bookmarks = bookmarks
        self.minutes = minutes
        self.chatHistory = chatHistory
        self.toolProposals = toolProposals
        self.lastExportedMarkdownPath = lastExportedMarkdownPath
        self.customMarkdownOverride = customMarkdownOverride
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, createdAt, duration, audioFilePath, segments, speakerAliases
        case userNotes, bookmarks, minutes, chatHistory, toolProposals
        case lastExportedMarkdownPath, customMarkdownOverride
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? 0
        let decodedAudioPath = try c.decodeIfPresent(String.self, forKey: .audioFilePath)
        if let decodedAudioPath,
           decodedAudioPath.contains("/Application Support/MeetingAgent/Audio/") {
            let migratedAudioPath = decodedAudioPath.replacingOccurrences(
                of: "/Application Support/MeetingAgent/Audio/",
                with: "/Application Support/axis-meeting/Audio/"
            )
            audioFilePath = FileManager.default.fileExists(atPath: migratedAudioPath)
                ? migratedAudioPath
                : decodedAudioPath
        } else {
            audioFilePath = decodedAudioPath
        }
        segments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .segments) ?? []
        speakerAliases = try c.decodeIfPresent([String: String].self, forKey: .speakerAliases) ?? ["ME": "我"]
        userNotes = try c.decodeIfPresent(String.self, forKey: .userNotes) ?? ""
        bookmarks = try c.decodeIfPresent([MeetingBookmark].self, forKey: .bookmarks) ?? []
        minutes = try c.decodeIfPresent(MeetingMinutes.self, forKey: .minutes)
        chatHistory = try c.decodeIfPresent([AgentChatMessage].self, forKey: .chatHistory) ?? []
        toolProposals = try c.decodeIfPresent([AgentToolProposal].self, forKey: .toolProposals) ?? []
        lastExportedMarkdownPath = try c.decodeIfPresent(String.self, forKey: .lastExportedMarkdownPath)
        customMarkdownOverride = try c.decodeIfPresent(String.self, forKey: .customMarkdownOverride)
    }

    public func resolvedSpeakerName(for speakerID: String) -> String {
        if let alias = speakerAliases[speakerID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !alias.isEmpty {
            return alias
        }
        return speakerID
    }

    public var uniqueSpeakerIDs: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for segment in segments {
            if seen.insert(segment.speakerID).inserted {
                ordered.append(segment.speakerID)
            }
        }
        return ordered
    }

    public var resolvedParticipants: [String] {
        uniqueSpeakerIDs.map { resolvedSpeakerName(for: $0) }
    }

    public var plainTranscriptText: String {
        segments
            .sorted { $0.startTime < $1.startTime }
            .map { seg in
                let star = seg.isStarred ? "⭐ " : ""
                return "[\(seg.formattedTimestamp)] \(star)\(resolvedSpeakerName(for: seg.speakerID)): \(seg.text)"
            }
            .joined(separator: "\n")
    }

    /// 判断标题是否仍为系统默认生成的「会议记录 MM-dd HH:mm」占位名
    public var hasDefaultPlaceholderTitle: Bool {
        title.hasPrefix("会议记录 ")
    }
}

// MARK: - Right Pane Tabs (供快捷键与视图共享)

public enum InspectorPaneTab: String, Codable, Sendable, CaseIterable, Identifiable {
    case minutes = "结构化纪要"
    case markdown = "Markdown 预览"
    case agentChat = "Agent 问答与工具"

    public var id: String { rawValue }
}

// MARK: - Markdown Templates

public enum MarkdownTemplateStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case standard = "standard"
    case technicalReview = "technical_review"
    case oneOnOne = "one_on_one"
    case concise = "concise"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "常规会议纪要 (Obsidian 兼容)"
        case .technicalReview: return "技术评审 / 架构会议"
        case .oneOnOne: return "1-on-1 沟通记录"
        case .concise: return "极简结论与待办"
        }
    }
}
