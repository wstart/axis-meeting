import Foundation
import Testing
@testable import MeetingAgentCore

// MARK: - Mock LLM Engine (纯离线确定性测试，绝不调用麦克风/网络/大模型)

private actor MockLLMEngine: LLMEngine {
    nonisolated let displayName = "MockOfflineLLM"
    nonisolated let contextWindowChars: Int
    private var recordedPrompts: [String] = []
    private let responder: @Sendable (LLMGenerationRequest) -> String

    init(
        contextWindowChars: Int = 10_000,
        responder: @escaping @Sendable (LLMGenerationRequest) -> String
    ) {
        self.contextWindowChars = contextWindowChars
        self.responder = responder
    }

    func generate(
        request: LLMGenerationRequest,
        onToken: (@Sendable (String) -> Void)?
    ) async throws -> String {
        recordedPrompts.append(request.userPrompt)
        let reply = responder(request)
        onToken?(reply)
        return reply
    }

    func unload() async {}

    func callCount() -> Int {
        recordedPrompts.count
    }
}

// MARK: - 1. Markdown Exporter Tests

@Test func markdownExporterRendersFrontmatterAliasesAndObsidianCallout() throws {
    let fixedDate = Date(timeIntervalSince1970: 1_764_568_800) // 2025-12-01
    let record = MeetingRecord(
        title: "Q4 架构/评审: 会议",
        createdAt: fixedDate,
        duration: 2715,
        segments: [
            TranscriptSegment(
                startTime: 12,
                endTime: 25,
                speakerID: "ME",
                text: "今天确定离线 Agent 的 Markdown 导出规范。",
                source: .microphone
            ),
            TranscriptSegment(
                startTime: 28,
                endTime: 45,
                speakerID: "Speaker 1",
                text: "建议默认带 YAML Frontmatter 和 Obsidian 折叠块。",
                source: .systemAudio
            )
        ],
        speakerAliases: ["ME": "我", "Speaker 1": "张工"],
        minutes: MeetingMinutes(
            oneLineSummary: "敲定纯原生离线会议 Agent 架构，由 Speaker 1 负责验证导出。",
            decisions: [
                DecisionItem(summary: "采用纯 Swift 原生实现", rationale: "零 Python 依赖")
            ],
            actionItems: [
                ActionItem(title: "完善 MD 模板", owner: "Speaker 1", dueDateText: "2026-12-05")
            ],
            topics: [
                TopicSection(
                    title: "导出格式",
                    keyPoints: ["YAML Frontmatter", "行动项复选框"],
                    openQuestions: ["是否同步归档音频"]
                )
            ],
            tags: ["meeting", "架构"],
            relatedMeetingTitles: ["2026-11-24_周会纪要"],
            modelUsed: "MLX: Qwen3-8B-4bit"
        )
    )

    let exporter = MarkdownExporter()
    let md = exporter.render(record: record, options: MarkdownExportOptions(template: .technicalReview))

    // 验证 YAML Frontmatter 与真实姓名全局替换
    #expect(md.contains("---"))
    #expect(md.contains("title: \"Q4 架构/评审: 会议\""))
    #expect(md.contains("  - 张工"))
    #expect(md.contains("tech-review"))
    #expect(md.contains("敲定纯原生离线会议 Agent 架构，由 张工 负责验证导出。"))
    #expect(md.contains("- [ ] **@张工** 完善 MD 模板 📅 2026-12-05"))
    #expect(md.contains("## 架构与技术决策"))
    #expect(md.contains("- [[2026-11-24_周会纪要]]"))
    #expect(md.contains("> [!abstract]- 点击展开完整逐字稿（含时间轴）"))
    #expect(md.contains("> - **[00:28] 张工**：建议默认带 YAML Frontmatter"))

    // 验证文件命名清洗与磁盘落盘
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("MeetingAgentMDTest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let result = try exporter.export(record: record, toDirectory: tempDir)
    #expect(!result.fileURL.lastPathComponent.contains("/"))
    #expect(!result.fileURL.lastPathComponent.contains(":"))
    #expect(result.fileURL.pathExtension == "md")
    let diskText = try String(contentsOf: result.fileURL, encoding: .utf8)
    #expect(diskText == result.markdownContent)
}

// MARK: - 2. SQLite + FTS5 MeetingStore Tests

@Test func meetingStorePersistsAndSearchesChineseAndEnglishContent() async throws {
    let dbURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("meeting-store-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: dbURL) }

    let store = try MeetingStore(databaseURL: dbURL)

    let m1 = MeetingRecord(
        title: "供应链风控复盘",
        duration: 600,
        segments: [
            TranscriptSegment(
                startTime: 1,
                endTime: 10,
                speakerID: "ME",
                text: "我们需要在 SwiftUI 中集成 Core Audio Process Tap。",
                source: .microphone
            )
        ],
        minutes: MeetingMinutes(oneLineSummary: "完成供应链复盘并确定音频架构")
    )
    let m2 = MeetingRecord(
        title: "前端样式评审",
        duration: 300,
        segments: [
            TranscriptSegment(
                startTime: 2,
                endTime: 8,
                speakerID: "ME",
                text: "确认菜单栏图标的暗色模式适配。",
                source: .microphone
            )
        ]
    )

    try await store.save(m1)
    try await store.save(m2)

    let all = try await store.fetchAll()
    #expect(all.count == 2)

    let enHits = try await store.search(query: "Process Tap")
    #expect(enHits.contains { $0.id == m1.id })

    let zhHits = try await store.search(query: "暗色模式")
    #expect(zhHits.contains { $0.id == m2.id })

    try await store.delete(id: m2.id)
    let afterDelete = try await store.fetchAll()
    #expect(afterDelete.count == 1)
    #expect(afterDelete.first?.id == m1.id)
}

// MARK: - 3. Synthetic Audio Pipeline Tests (零麦克风访问，仅使用内存合成正弦波)

@Test func syntheticAudioWriteReadResampleAndVADSegmentation() throws {
    let sampleRate = 16_000
    // 构造 5 秒合成音频：0-1s 静音，1-2.5s 440Hz 语音模拟，2.5-3.5s 静音，3.5-4.5s 660Hz 语音模拟，4.5-5s 静音
    var samples = [Float](repeating: 0, count: sampleRate * 5)
    for i in (sampleRate * 1)..<(sampleRate * 25 / 10) {
        samples[i] = 0.25 * sin(2 * .pi * 440 * Float(i) / Float(sampleRate))
    }
    for i in (sampleRate * 35 / 10)..<(sampleRate * 45 / 10) {
        samples[i] = 0.20 * sin(2 * .pi * 660 * Float(i) / Float(sampleRate))
    }

    let wavURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("synthetic-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: wavURL) }

    try AudioFileLoader.write16kMonoWAV(samples: samples, to: wavURL)
    let loaded = try AudioFileLoader.load16kMonoSamples(from: wavURL)
    #expect(abs(loaded.duration - 5.0) < 0.05)

    let windows = FluidAudioEngine.segmentSpeechWindows(samples: loaded.samples, sampleRate: loaded.sampleRate)
    #expect(windows.count == 2)

    // 验证重采样和双轨混音纯数学逻辑
    let resampled = AudioCaptureManager.linearResample(samples, fromRate: 48_000, toRate: 16_000)
    #expect(abs(resampled.count - samples.count / 3) <= 2)

    let mixed = AudioCaptureManager.mixTracks(mic: [0.5, -0.5], system: [0.5, 0.25])
    #expect(mixed.count == 2)
    #expect(mixed[0] <= 1.0 && mixed[0] > 0.7)
}

@Test func transcriptPostProcessorAlignsSpeakersAndMergesAdjacentSegments() {
    let segs = [
        TranscriptSegment(startTime: 0.0, endTime: 2.0, speakerID: "Speaker 1", text: "第一句", source: .systemAudio),
        TranscriptSegment(startTime: 2.5, endTime: 4.0, speakerID: "Speaker 1", text: "第二句", source: .systemAudio),
        TranscriptSegment(startTime: 5.0, endTime: 8.0, speakerID: "Speaker 1", text: "第三句", source: .systemAudio)
    ]
    let turns = [
        SpeakerTurn(speakerID: "Speaker 1", startTime: 0.0, endTime: 4.5),
        SpeakerTurn(speakerID: "Speaker 2", startTime: 4.8, endTime: 9.0)
    ]

    let assigned = TranscriptPostProcessor.assignSpeakers(segments: segs, turns: turns)
    let merged = TranscriptPostProcessor.mergeSortedSegments(assigned)
    #expect(merged.count == 2)
    #expect(merged[0].speakerID == "Speaker 1")
    #expect(merged[0].text == "第一句第二句")
    #expect(merged[1].speakerID == "Speaker 2")
}

// MARK: - 4. Agent Orchestrator, Think-Tag Stripping & Map-Reduce Tests

@Test func agentOrchestratorParsesQwenThinkOutputAndSupportsMapReduce() async throws {
    let dbURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("orchestrator-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: dbURL) }
    let store = try MeetingStore(databaseURL: dbURL)

    // 先存一条历史会议验证 RAG 注入
    let oldMeeting = MeetingRecord(
        title: "离线会议方案初稿",
        segments: [
            TranscriptSegment(startTime: 0, endTime: 5, speakerID: "ME", text: "初稿讨论离线会议方案。", source: .microphone)
        ]
    )
    try await store.save(oldMeeting)

    // 构造一段较长逐字稿触发 Map-Reduce（mock 上下文设为 1800 字符）
    let longLine = String(repeating: "讨论离线会议纪要细节与测试方案。", count: 40)
    let segments: [TranscriptSegment] = (0..<6).map { (i: Int) -> TranscriptSegment in
        let speaker = (i % 2 == 0) ? "ME" : "Speaker 1"
        let trackSource: AudioTrackSource = (i % 2 == 0) ? .microphone : .systemAudio
        return TranscriptSegment(
            startTime: TimeInterval(i * 20),
            endTime: TimeInterval(i * 20 + 18),
            speakerID: speaker,
            text: longLine,
            source: trackSource
        )
    }
    let current = MeetingRecord(title: "离线会议方案终审", duration: 120, segments: segments)

    let mockLLM = MockLLMEngine(contextWindowChars: 1800) { request in
        if request.systemPrompt.contains("会议信息压缩助手") {
            return "- 阶段摘要：确认纯 Swift 原生与 Markdown 导出。"
        }
        return """
        <think>
        需要汇总各分段摘要并生成合法 JSON。
        </think>
        ```json
        {
          "oneLineSummary": "终审通过纯原生离线会议 Agent 方案。",
          "tags": ["meeting", "离线Agent"],
          "decisions": [{"summary": "导出统一使用 Markdown", "rationale": "便于 Obsidian 管理"}],
          "actionItems": [{"title": "交付 MVP 安装包", "owner": "ME", "dueDateText": "2026-12-05"}],
          "topics": [{"title": "工程架构", "keyPoints": ["SwiftUI + CoreAudio + MLX"], "openQuestions": []}]
        }
        ```
        """
    }

    let orchestrator = MeetingAgentOrchestrator(store: store)
    let (minutes, proposals) = try await orchestrator.generateMinutes(
        for: current,
        template: .standard,
        engine: mockLLM
    )

    let calls = await mockLLM.callCount()
    #expect(calls >= 3) // 多次 Map 分块压缩 + 1 次 Reduce 汇总
    #expect(minutes.oneLineSummary == "终审通过纯原生离线会议 Agent 方案。")
    #expect(minutes.decisions.count == 1)
    #expect(minutes.actionItems.count == 1)
    #expect(proposals.count == 1)
    #expect(proposals.first?.kind == .createReminder)
    #expect(proposals.first?.status == .pending)
}

@Test func agentChatExtractsToolProposalsCleanly() {
    let raw = """
    <think>用户要求创建提醒。</think>
    好的，已为你整理提醒事项提案，请确认后写入系统提醒事项。
    ```json
    {"proposals":[{"kind":"createReminder","title":"提交架构文档","detail":"会议确认项","dueDateISO":"2026-12-05T10:00:00+08:00"}]}
    ```
    """
    let (reply, proposals) = MeetingPromptBuilder.parseToolProposals(from: raw)
    #expect(!reply.contains("<think>"))
    #expect(!reply.contains("```json"))
    #expect(reply.contains("已为你整理提醒事项提案"))
    #expect(proposals.count == 1)
    #expect(proposals[0].kind == .createReminder)
    #expect(proposals[0].title == "提交架构文档")
}

// MARK: - 5. ModelScope URL Parsing & File Pattern Matching Tests

@Test func modelScopeURLParserAndGlobMatcher() throws {
    let fullURL = try ModelScopeRepoReference.parse("https://modelscope.cn/models/Qwen/Qwen3-8B-MLX-4bit")
    #expect(fullURL.baseURL == "https://modelscope.cn")
    #expect(fullURL.repoID == "Qwen/Qwen3-8B-MLX-4bit")
    #expect(fullURL.fileDownloadURL(for: "config.json")?.absoluteString == "https://modelscope.cn/models/Qwen/Qwen3-8B-MLX-4bit/resolve/master/config.json")

    let filesSubpage = try ModelScopeRepoReference.parse("https://www.modelscope.cn/models/mlx-community/Qwen3-8B-4bit/files")
    #expect(filesSubpage.repoID == "mlx-community/Qwen3-8B-4bit")

    let shortID = try ModelScopeRepoReference.parse("Qwen/Qwen3-14B-MLX-4bit")
    #expect(shortID.baseURL == "https://modelscope.cn")
    #expect(shortID.repoID == "Qwen/Qwen3-14B-MLX-4bit")

    // 回归测试：绝不能把本地文件系统路径误解析为 ModelScope repoID（如 /Users/bbc/... -> Users/bbc）
    #expect(throws: ModelScopeDownloadError.self) {
        _ = try ModelScopeRepoReference.parse("/Users/bbc/.cache/huggingface/hub/models--mlx-community--Qwen3-0.6B-bf16")
    }
    #expect(throws: ModelScopeDownloadError.self) {
        _ = try ModelScopeRepoReference.parse("~/models/Qwen3-8B")
    }

    #expect(ModelScopeDownloader.matches(path: "model-00001-of-00002.safetensors", patterns: ["*.safetensors", "*.json"]))
    #expect(ModelScopeDownloader.matches(path: "tokenizer_config.json", patterns: ["*.safetensors", "*.json"]))
    #expect(!ModelScopeDownloader.matches(path: "README.md", patterns: ["*.safetensors", "*.json"]))
}

// MARK: - 6. Real Local SenseVoice Offline Transcription Verification (仅用合成文件，零麦克风)

@Test func fluidAudioLocalSenseVoiceTranscribesSyntheticChineseWAV() async throws {
    let wavURL = URL(fileURLWithPath: "/tmp/meeting_tts_zh.wav")
    let status = FluidAudioEngine.inspectModelStatus()
    guard FileManager.default.fileExists(atPath: wavURL.path), status.senseVoiceReady else {
        return
    }

    let engine = FluidAudioEngine()
    let segments = try await engine.transcribeFile(
        url: wavURL,
        source: .importedFile,
        defaultSpeakerID: "ME",
        enableDiarization: false,
        localeIdentifier: "zh-CN",
        onProgress: nil
    )
    let joined = segments.map(\.text).joined(separator: " ")
    print("SenseVoice real transcript:", joined)
    #expect(!segments.isEmpty)
    #expect(joined.contains("会议") || joined.contains("评审") || joined.contains("导出"))
}

// MARK: - 7. v0.2.0 Refactor Verification Tests (零麦克风、纯内存与磁盘测试)

@Test func streamingWAVWriterStreamsToDiskWithConstantMemory() throws {
    let tempURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("stream-writer-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: tempURL) }

    let writer = try StreamingWAVWriter(url: tempURL)
    let chunk1 = (0..<8000).map { i in 0.3 * sin(2 * Float.pi * 440 * Float(i) / 16_000) }
    let chunk2 = (0..<8000).map { i in 0.1 * sin(2 * Float.pi * 880 * Float(i) / 16_000) }

    writer.append(chunk1)
    writer.append(chunk2)
    writer.close()

    let stats = writer.snapshotStats()
    #expect(stats.totalFrames == 16_000)
    #expect(stats.peakRMS > 0.15)

    let loaded = try AudioFileLoader.load16kMonoSamples(from: tempURL)
    #expect(abs(loaded.duration - 1.0) < 0.02)
}

@Test func markdownExporterSupportsNotesBookmarksStarsOverrideAndBatchExport() throws {
    let fixedDate = Date(timeIntervalSince1970: 1_764_568_800)
    let m1 = MeetingRecord(
        title: "产品周会",
        createdAt: fixedDate,
        duration: 600,
        segments: [
            TranscriptSegment(
                startTime: 15,
                endTime: 22,
                speakerID: "ME",
                text: "这句结论非常重要。",
                source: .microphone,
                isStarred: true
            )
        ],
        userNotes: "老板强调周五前必须发版。",
        bookmarks: [MeetingBookmark(timestamp: 15, label: "关键发版节点")],
        minutes: MeetingMinutes(suggestedTitle: "V2 发版周会", oneLineSummary: "周五发版")
    )
    var m2 = MeetingRecord(
        title: "产品周会", // 同时间同标题，验证批量导出防重名覆盖
        createdAt: fixedDate,
        duration: 300
    )
    m2.customMarkdownOverride = "# 手动微调版纪要\n\n已人工确认。"

    let exporter = MarkdownExporter()
    let rendered = exporter.render(record: m1)
    #expect(rendered.contains("## 会中随手记与重点打点"))
    #expect(rendered.contains("老板强调周五前必须发版"))
    #expect(rendered.contains("关键发版节点"))
    #expect(rendered.contains("⭐"))

    let batchDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("batch-md-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: batchDir) }

    let exportedURLs = try exporter.exportAll(records: [m1, m2], toDirectory: batchDir)
    #expect(exportedURLs.count == 2)
    #expect(Set(exportedURLs.map(\.lastPathComponent)).count == 2)

    let secondContent = try String(contentsOf: exportedURLs[1], encoding: .utf8)
    #expect(secondContent.contains("# 手动微调版纪要"))
}

@Test func storeIndexesUserNotesAndSuggestedTitleParsedByOrchestrator() async throws {
    let dbURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("store-v2-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: dbURL) }

    let store = try MeetingStore(databaseURL: dbURL)
    let record = MeetingRecord(
        title: "会议记录 12-01 23:00",
        segments: [
            TranscriptSegment(startTime: 1, endTime: 6, speakerID: "ME", text: "讨论 100%_纯离线架构演进。", source: .microphone)
        ],
        userNotes: "特别备忘：使用 StreamingWAVWriter 防丢录音",
        bookmarks: [MeetingBookmark(timestamp: 3, label: "流式写盘决策")]
    )
    try await store.save(record)

    let noteHits = try await store.search(query: "StreamingWAVWriter")
    #expect(noteHits.contains { $0.id == record.id })

    let specialCharHits = try await store.search(query: "100%_纯离线")
    #expect(specialCharHits.contains { $0.id == record.id })

    let mockLLM = MockLLMEngine { req in
        // 确认随手记与打点被注入了 Prompt
        #expect(req.userPrompt.contains("StreamingWAVWriter"))
        #expect(req.userPrompt.contains("流式写盘决策"))
        return """
        {
          "suggestedTitle": "纯离线流式录音架构评审",
          "oneLineSummary": "确定采用 StreamingWAVWriter 边录边写盘。",
          "tags": ["meeting"],
          "decisions": [],
          "actionItems": [],
          "topics": []
        }
        """
    }

    let orchestrator = MeetingAgentOrchestrator(store: store)
    let (minutes, _) = try await orchestrator.generateMinutes(
        for: record,
        template: .standard,
        engine: mockLLM
    )
    #expect(minutes.suggestedTitle == "纯离线流式录音架构评审")
    #expect(record.hasDefaultPlaceholderTitle == true)
}

// MARK: - 8. v0.2.2 OpenAI & Anthropic/Claude Code Compatible API Engine Tests (纯离线解析测试，零麦克风)

@Test func compatibleAPIEngineResolvesEndpointsAndParsesBothProtocols() throws {
    // 1. Anthropic / Claude Code 端点智能拼接
    let claudeLocal = try CompatibleAPILLMEngine.resolveEndpointURL(
        baseURL: "http://127.0.0.1:1234",
        style: .anthropicCompatible
    )
    #expect(claudeLocal.absoluteString == "http://127.0.0.1:1234/v1/messages")

    let claudeWithV1 = try CompatibleAPILLMEngine.resolveEndpointURL(
        baseURL: "http://127.0.0.1:1234/v1/",
        style: .anthropicCompatible
    )
    #expect(claudeWithV1.absoluteString == "http://127.0.0.1:1234/v1/messages")

    // 2. OpenAI 兼容端点智能拼接（支持 /v1、根路径及 /v4 自定义网关）
    let openAILocalV1 = try CompatibleAPILLMEngine.resolveEndpointURL(
        baseURL: "http://127.0.0.1:1234/v1",
        style: .openAICompatible
    )
    #expect(openAILocalV1.absoluteString == "http://127.0.0.1:1234/v1/chat/completions")

    let openAILocalRoot = try CompatibleAPILLMEngine.resolveEndpointURL(
        baseURL: "http://127.0.0.1:1234",
        style: .openAICompatible
    )
    #expect(openAILocalRoot.absoluteString == "http://127.0.0.1:1234/v1/chat/completions")

    let openAICustomV4 = try CompatibleAPILLMEngine.resolveEndpointURL(
        baseURL: "https://open.bigmodel.cn/api/paas/v4",
        style: .openAICompatible
    )
    #expect(openAICustomV4.absoluteString == "https://open.bigmodel.cn/api/paas/v4/chat/completions")

    // 3. /v1/models 发现地址拼接
    let modelsFromRoot = try CompatibleAPILLMEngine.resolveModelsURL(baseURL: "http://127.0.0.1:1234")
    #expect(modelsFromRoot.absoluteString == "http://127.0.0.1:1234/v1/models")
    let modelsFromV1 = try CompatibleAPILLMEngine.resolveModelsURL(baseURL: "http://127.0.0.1:1234/v1")
    #expect(modelsFromV1.absoluteString == "http://127.0.0.1:1234/v1/models")

    // 4. 非流式响应体解析（含 thinking 块过滤）
    let openAIJSON = """
    {"choices":[{"message":{"role":"assistant","reasoning_content":"先思考","content":"最终总结结论"}}]}
    """.data(using: .utf8)!
    let parsedOpenAI = try CompatibleAPILLMEngine.parseNonStreamingBody(data: openAIJSON, style: .openAICompatible)
    #expect(parsedOpenAI == "最终总结结论")

    let anthropicJSON = """
    {"content":[{"type":"thinking","thinking":"思考过程"},{"type":"text","text":"Claude Code 兼容总结"}]}
    """.data(using: .utf8)!
    let parsedAnthropic = try CompatibleAPILLMEngine.parseNonStreamingBody(data: anthropicJSON, style: .anthropicCompatible)
    #expect(parsedAnthropic == "Claude Code 兼容总结")

    // 5. SSE 流式增量行解析
    let openAISSE = #"{"choices":[{"delta":{"content":"流式片段A"}}]}"#
    #expect(CompatibleAPILLMEngine.parseSSEDataLine(openAISSE, style: .openAICompatible) == "流式片段A")

    let anthropicSSE = #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"流式片段B"}}"#
    #expect(CompatibleAPILLMEngine.parseSSEDataLine(anthropicSSE, style: .anthropicCompatible) == "流式片段B")

    // 6. Think 开关请求载荷校验（覆盖本地 127.0.0.1:1234 双协议、官方 Anthropic 及智谱网关）
    let sampleReq = LLMGenerationRequest(systemPrompt: "sys", userPrompt: "hi", maxTokens: 256, temperature: 0.2)

    let claudeLocalThinkOff = CompatibleAPILLMEngine.buildRequestPayload(
        style: .anthropicCompatible,
        baseURL: "http://127.0.0.1:1234",
        modelName: "axis_model",
        request: sampleReq,
        stream: false,
        enableThinking: false
    )
    #expect((claudeLocalThinkOff["thinking"] as? [String: Any])?["type"] as? String == "disabled")
    #expect((claudeLocalThinkOff["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == false)

    let claudeLocalThinkOn = CompatibleAPILLMEngine.buildRequestPayload(
        style: .anthropicCompatible,
        baseURL: "http://127.0.0.1:1234",
        modelName: "axis_model",
        request: sampleReq,
        stream: false,
        enableThinking: true
    )
    let thinkingDict = claudeLocalThinkOn["thinking"] as? [String: Any]
    let budget = thinkingDict?["budget_tokens"] as? Int ?? 0
    let maxTok = claudeLocalThinkOn["max_tokens"] as? Int ?? 0
    #expect(thinkingDict?["type"] as? String == "enabled")
    #expect(budget >= 1024)
    #expect(maxTok > budget)
    #expect((claudeLocalThinkOn["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == true)

    let officialAnthropicThinkOn = CompatibleAPILLMEngine.buildRequestPayload(
        style: .anthropicCompatible,
        baseURL: "https://api.anthropic.com",
        modelName: "claude-sonnet-4-6",
        request: sampleReq,
        stream: true,
        enableThinking: true
    )
    #expect(officialAnthropicThinkOn["chat_template_kwargs"] == nil)
    #expect(officialAnthropicThinkOn["temperature"] as? Float == 1.0)

    let openAILocalThinkOff = CompatibleAPILLMEngine.buildRequestPayload(
        style: .openAICompatible,
        baseURL: "http://127.0.0.1:1234/v1",
        modelName: "axis_model",
        request: sampleReq,
        stream: false,
        enableThinking: false
    )
    #expect(openAILocalThinkOff["enable_thinking"] as? Bool == false)
    #expect((openAILocalThinkOff["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == false)

    let openAILocalThinkOn = CompatibleAPILLMEngine.buildRequestPayload(
        style: .openAICompatible,
        baseURL: "http://127.0.0.1:1234/v1",
        modelName: "axis_model",
        request: sampleReq,
        stream: false,
        enableThinking: true
    )
    #expect(openAILocalThinkOn["enable_thinking"] as? Bool == true)
    #expect((openAILocalThinkOn["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == true)

    // 7. SSE 思考增量与正文增量分离解析
    let openAIThinkSSE = #"{"choices":[{"delta":{"reasoning_content":"思考片段"}}]}"#
    #expect(CompatibleAPILLMEngine.parseSSEStreamPiece(openAIThinkSSE, style: .openAICompatible).thinkingDelta == "思考片段")
    let anthropicThinkSSE = #"{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"思考B"}}"#
    #expect(CompatibleAPILLMEngine.parseSSEStreamPiece(anthropicThinkSSE, style: .anthropicCompatible).thinkingDelta == "思考B")
}

// MARK: - 9. axis-meeting v1.0.0 Low-Latency Live VAD Buffer & Brand Migration Tests (纯合成波形，零麦克风)

@Test func liveChunkRollingBufferFlushesShortPhrasesLowLatencyPausesAndTail() throws {
    let buffer = LiveChunkRollingBuffer(source: .microphone)
    let sr = 16_000

    // 1) 前置 2.2s 纯静音应自动丢弃并推进时间戳起点，不阻塞后续首字时间
    let leadingSilence = [Float](repeating: 0, count: Int(Double(sr) * 2.2))
    let silenceChunks = buffer.append(leadingSilence)
    #expect(silenceChunks.isEmpty)

    // 2) 0.5s 短句语音（如“好的”）+ 0.6s 停顿静音（总长 1.1s < 1.4s）应触发短句尾音自动 Flush！
    let shortSpeech = (0..<Int(Double(sr) * 0.5)).map { i in
        0.18 * sin(2 * Float.pi * 440 * Float(i) / Float(sr))
    }
    let shortPause = [Float](repeating: 0, count: Int(Double(sr) * 0.6))
    let shortUtteranceChunks = buffer.append(shortSpeech + shortPause)
    #expect(shortUtteranceChunks.count == 1)
    #expect(shortUtteranceChunks[0].startTime >= 1.9) // 纯静音丢弃后起点已推进至 ~2.0s

    // 3) 停止录音前剩余 0.45s 尾音（无后续静音），调用 flushRemaining() 绝不丢句
    let tailSpeech = (0..<Int(Double(sr) * 0.45)).map { i in
        0.20 * sin(2 * Float.pi * 520 * Float(i) / Float(sr))
    }
    _ = buffer.append(tailSpeech)
    let flushedTail = buffer.flushRemaining()
    #expect(flushedTail != nil)
    #expect((flushedTail?.samples.count ?? 0) >= 4_000)

    // 4) 品牌与旧版 JSON 配置向后兼容解码验证
    #expect(MeetingAgentCoreVersion.appName == "axis-meeting")
    #expect(MeetingAgentCoreVersion.current == "1.0.4")

    let legacySettingsJSON = """
    {"llmBackend":"anthropic_api","apiBaseURL":"http://127.0.0.1:1234","apiModelName":"axis_model"}
    """.data(using: .utf8)!
    let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacySettingsJSON)
    #expect(decodedLegacy.apiModelName == "axis_model")
    #expect(decodedLegacy.hasCompletedOnboarding == false)
}

// MARK: - 10. Legacy Minutes Self-Healing & Null-Safe Latest Format Regeneration Tests

@Test func parseMinutesJSONHandlesNullItemsSanitizesPlaceholdersAndHealsLegacyEmbeddedJSON() throws {
    // 1) 包含 null 决策项、尾随逗号与模板占位废词的模型输出，不应降级把 JSON 塞进 oneLineSummary
    let messyOutput = """
    ```json
    {
      "suggestedTitle": "Q4 发布流程敲定",
      "oneLineSummary": "确认发布流程改为两阶段灰度。",
      "tags": ["meeting", "关键词标签", "发布"],
      "decisions": [
        {"summary": null, "rationale": null},
        {"summary": "已拍板的决策", "rationale": "未提供"},
        {"summary": "启用两阶段灰度发布", "rationale": "降低线上回归风险"}
      ],
      "actionItems": [
        {"title": null, "owner": null, "dueDateText": null},
        {"title": "编写灰度回滚脚本", "owner": "负责人姓名", "dueDateText": "未提供",}
      ],
      "topics": [
        {"title": "灰度方案", "keyPoints": ["先放量 10%", null], "openQuestions": ["待确认问题", "监控阈值多少？"]}
      ]
    }
    ```
    """
    let parsed = MeetingPromptBuilder.parseMinutesJSON(messyOutput, modelUsed: "ClaudeAPI: axis_model")
    #expect(parsed.suggestedTitle == "Q4 发布流程敲定")
    #expect(parsed.oneLineSummary == "确认发布流程改为两阶段灰度。")
    #expect(parsed.tags == ["meeting", "发布"])
    #expect(parsed.decisions.count == 1)
    #expect(parsed.decisions.first?.summary == "启用两阶段灰度发布")
    #expect(parsed.actionItems.count == 1)
    #expect(parsed.actionItems.first?.title == "编写灰度回滚脚本")
    #expect(parsed.actionItems.first?.owner == "待认领")
    #expect(parsed.actionItems.first?.dueDateText == nil)
    #expect(parsed.topics.first?.openQuestions == ["监控阈值多少？"])

    // 2) 旧版本库中已损坏的记录（整段 JSON 被塞在 oneLineSummary 中）解码时应自动自愈为最新结构化格式
    let brokenLegacyMinutesJSON = """
    {
      "oneLineSummary": "{\\n  \\"oneLineSummary\\": \\"无法完成会议记录\\",\\n  \\"tags\\": [\\"meeting\\", \\"关键词标签\\"],\\n  \\"decisions\\": [{\\"summary\\": null, \\"rationale\\": null}],\\n  \\"actionItems\\": [{\\"title\\": \\"确认会议记录完成\\", \\"owner\\": \\"用户\\", \\"dueDateText\\": \\"2026-12-05\\"}],\\n  \\"topics\\": [{\\"title\\": \\"议题标题\\", \\"keyPoints\\": [\\"无法完成会议记录\\"], \\"openQuestions\\": [\\"待确认问题\\"]}]\\n}",
      "decisions": [],
      "actionItems": [],
      "topics": [],
      "tags": ["meeting"],
      "modelUsed": "MLX: Qwen3-0.6B"
    }
    """.data(using: .utf8)!
    let dec = JSONDecoder()
    dec.dateDecodingStrategy = .iso8601
    let healed = try dec.decode(MeetingMinutes.self, from: brokenLegacyMinutesJSON)
    #expect(!healed.oneLineSummary.hasPrefix("{"))
    #expect(healed.oneLineSummary == "无法完成会议记录")
    #expect(healed.decisions.isEmpty)
    #expect(healed.actionItems.count == 1)
    #expect(healed.actionItems.first?.title == "确认会议记录完成")
    #expect(healed.actionItems.first?.owner == "用户")
}

// MARK: - 11. v1.0.3 Multi-Format Parsing, Streaming Preview & Self-Healing Regression Tests

@Test func v103ParseMinutesHandlesWrappedAliasJSONStringArraysAndRawNewlines() {
    let raw = """
    {
      "minutes": {
        "suggested_title": "版本联调
    推进会",
        "executive_summary": "明确周五前完成联调并启动发版打包。",
        "tags": "联调, 发版",
        "decisions": [
          {"decision": "联调周五前完成", "reason": "发版节点"},
          "保持现有接口协议不变"
        ],
        "actionItems": [
          {"task": "完成联调", "assignee": "张工", "deadline": "周五"},
          "@李工 准备回归用例 📅 周四"
        ],
        "key_points": [
          "后端接口已完成冻结",
          "客户端重点验证离线场景"
        ],
        "open_questions": [
          "灰度放量比例是否调整？"
        ]
      }
    }
    """

    let parsed = MeetingPromptBuilder.parseMinutesJSON(raw, modelUsed: "MockOfflineLLM")
    #expect(parsed.suggestedTitle == "版本联调\n推进会")
    #expect(parsed.oneLineSummary == "明确周五前完成联调并启动发版打包。")
    #expect(!parsed.oneLineSummary.hasPrefix("{"))
    #expect(parsed.tags == ["联调", "发版"])
    #expect(parsed.decisions.count == 2)
    #expect(parsed.decisions[0].summary == "联调周五前完成")
    #expect(parsed.decisions[0].rationale == "发版节点")
    #expect(parsed.decisions[1].summary == "保持现有接口协议不变")
    #expect(parsed.actionItems.count == 2)
    #expect(parsed.actionItems[0].title == "完成联调")
    #expect(parsed.actionItems[0].owner == "张工")
    #expect(parsed.actionItems[0].dueDateText == "周五")
    #expect(parsed.actionItems[1].title == "准备回归用例")
    #expect(parsed.actionItems[1].owner == "李工")
    #expect(parsed.actionItems[1].dueDateText == "周四")
    #expect(parsed.topics.count == 1)
    #expect(parsed.topics[0].keyPoints == ["后端接口已完成冻结", "客户端重点验证离线场景"])
    #expect(parsed.topics[0].openQuestions == ["灰度放量比例是否调整？"])
}

@Test func v103UnclosedThinkingBlocksNeverLeakEnglishDraftIntoSummary() {
    let unclosedThinkWithJSON = """
    <think>
    Thinking in English: first I should summarize the decision and action items...
    {
      "oneLineSummary": "完成核心解析模块改造。",
      "decisions": ["统一走容错解析管线"],
      "actionItems": [],
      "topics": []
    }
    """
    let parsedWithJSON = MeetingPromptBuilder.parseMinutesJSON(unclosedThinkWithJSON, modelUsed: "MockOfflineLLM")
    #expect(parsedWithJSON.oneLineSummary == "完成核心解析模块改造。")
    #expect(!parsedWithJSON.oneLineSummary.contains("Thinking in English"))
    #expect(parsedWithJSON.decisions.count == 1)
    #expect(parsedWithJSON.decisions[0].summary == "统一走容错解析管线")

    let pureUnclosedThink = "<think>Thinking in English about meeting details without closing tag or JSON output."
    let parsedPureThink = MeetingPromptBuilder.parseMinutesJSON(pureUnclosedThink, modelUsed: "MockOfflineLLM")
    #expect(!parsedPureThink.oneLineSummary.contains("Thinking in English"))
    #expect(parsedPureThink.oneLineSummary == "（模型未返回有效内容）")
}

@Test func v103MarkdownAndPlainParagraphFallbackClassifyIntoStructuredMinutes() {
    let markdownReply = """
    **一句话结论**：确定周五发版
    ## 核心决策
    - 采用新可视化看板
    ## 行动项
    - [ ] @张工 完成打包测试 📅 本周五
    ## 待确认问题
    - 是否需要兼容旧配置？
    """
    let mdParsed = MeetingPromptBuilder.parseMinutesJSON(markdownReply, modelUsed: "MockOfflineLLM")
    #expect(mdParsed.oneLineSummary == "确定周五发版")
    #expect(mdParsed.decisions.count == 1)
    #expect(mdParsed.decisions[0].summary == "采用新可视化看板")
    #expect(mdParsed.actionItems.count == 1)
    #expect(mdParsed.actionItems[0].title == "完成打包测试")
    #expect(mdParsed.actionItems[0].owner == "张工")
    #expect(mdParsed.actionItems[0].dueDateText == "本周五")
    #expect(mdParsed.actionItems[0].isCompleted == false)
    #expect(mdParsed.topics.count == 1)
    #expect(mdParsed.topics[0].openQuestions == ["是否需要兼容旧配置？"])

    let plainParagraph = "本周确认推进 v1.0.3 发版。所有离线测试已补齐！下周继续跟进性能监控。"
    let plainParsed = MeetingPromptBuilder.parseMinutesJSON(plainParagraph, modelUsed: "MockOfflineLLM")
    #expect(plainParsed.oneLineSummary == "本周确认推进 v1.0.3 发版。")
    #expect(plainParsed.topics.count == 1)
    #expect(plainParsed.topics[0].title == "核心要点梳理")
    #expect(plainParsed.topics[0].keyPoints == ["所有离线测试已补齐！", "下周继续跟进性能监控。"])
}

@Test func v103StreamingPreviewInspectsThinkingTitleSummaryAndCounts() {
    let thinkingPhase = "<think>\n正在梳理参会人观点与决策"
    let thinkingSnapshot = MeetingPromptBuilder.inspectStreamingPreview(thinkingPhase)
    #expect(thinkingSnapshot.isThinking == true)
    #expect(thinkingSnapshot.suggestedTitle == nil)
    #expect(thinkingSnapshot.partialSummary == nil)
    #expect(thinkingSnapshot.decisionsCount == 0)
    #expect(thinkingSnapshot.actionItemsCount == 0)
    #expect(thinkingSnapshot.topicsCount == 0)

    let partialJSONPhase = """
    <think>分析完成</think>
    ```json
    {
      "suggestedTitle": "v1.0.3 发布评审会",
      "oneLineSummary": "确定本周五发布并上线流式看板",
      "decisions": [
        {"summary": "采用流式提炼看板", "rationale": "避免暴露原始 JSON"},
        {"summary": "支持 4 宫格筛选"}
      ],
      "actionItems": [
        {"title": "完成回归测试", "owner": "QA"}
      ],
      "topics": [
        {"title": "交互改造", "keyPoints": ["全量原地交互"]
    """
    let partialSnapshot = MeetingPromptBuilder.inspectStreamingPreview(partialJSONPhase)
    #expect(partialSnapshot.isThinking == false)
    #expect(partialSnapshot.suggestedTitle == "v1.0.3 发布评审会")
    #expect(partialSnapshot.partialSummary == "确定本周五发布并上线流式看板")
    #expect(partialSnapshot.decisionsCount == 2)
    #expect(partialSnapshot.actionItemsCount == 1)
    #expect(partialSnapshot.topicsCount == 1)
}

@Test func v103NormalizedLatestFormatSelfHealsMarkdownAndAliasJSONInSummary() {
    let legacyMarkdownMinutes = MeetingMinutes(
        oneLineSummary: """
        **核心结论**：完成看板重构
        ## 核心决策
        - 启用 4 宫格交互筛选
        ## 行动项
        - [ ] @王工 验证原地编辑 📅 周五
        """,
        modelUsed: "LegacyModel"
    )
    let healedMarkdown = legacyMarkdownMinutes.normalizedLatestFormat()
    #expect(healedMarkdown.oneLineSummary == "完成看板重构")
    #expect(healedMarkdown.decisions.count == 1)
    #expect(healedMarkdown.decisions[0].summary == "启用 4 宫格交互筛选")
    #expect(healedMarkdown.actionItems.count == 1)
    #expect(healedMarkdown.actionItems[0].title == "验证原地编辑")
    #expect(healedMarkdown.actionItems[0].owner == "王工")
    #expect(healedMarkdown.actionItems[0].dueDateText == "周五")

    let legacyAliasJSONMinutes = MeetingMinutes(
        oneLineSummary: """
        {"minutes":{"suggested_title":"历史纪要修复","summary":"还原别名 JSON 结构","decisions":[{"decision":"统一数据结构"}],"tasks":[{"task":"迁移历史库","assignee":"陈工","deadline":"明天"}],"key_points":["兼容旧字段"]}}
        """,
        modelUsed: "LegacyModel"
    )
    let healedAliasJSON = legacyAliasJSONMinutes.normalizedLatestFormat()
    #expect(healedAliasJSON.suggestedTitle == "历史纪要修复")
    #expect(healedAliasJSON.oneLineSummary == "还原别名 JSON 结构")
    #expect(!healedAliasJSON.oneLineSummary.hasPrefix("{"))
    #expect(healedAliasJSON.decisions.count == 1)
    #expect(healedAliasJSON.decisions[0].summary == "统一数据结构")
    #expect(healedAliasJSON.actionItems.count == 1)
    #expect(healedAliasJSON.actionItems[0].title == "迁移历史库")
    #expect(healedAliasJSON.actionItems[0].owner == "陈工")
    #expect(healedAliasJSON.actionItems[0].dueDateText == "明天")
    #expect(healedAliasJSON.topics.count == 1)
    #expect(healedAliasJSON.topics[0].keyPoints == ["兼容旧字段"])
}

// MARK: - 12. v1.0.4 Truncated JSON, Unescaped Inner Quotes & Fragmented Garbage Self-Healing Tests

@Test func v104TruncatedJSONInActionItemsNeverProducesLineByLineGarbage() throws {
    let truncatedRaw = """
    ```json
    {
      "suggestedTitle": "供应链报表改版评审",
      "oneLineSummary": "确定报表颜色标注修正与虚线分类规范。",
      "tags": ["meeting", "报表改版"],
      "decisions": [
        {"summary": "红色标注风险与供应商自建，蓝色标注安全与内网", "rationale": "降低视觉误判"}
      ],
      "actionItems": [
        {
          "title": "报表改版：颜色标注修正（红色标风险/供应商自建，蓝色标安全/内网），加虚线区分  分类",
          "owner": "报表制作方（我）",
          "dueDateText": null
        },
        {
          "title": "核对历史供应商台账
    """

    let parsed = MeetingPromptBuilder.parseMinutesJSON(truncatedRaw, modelUsed: "ClaudeAPI: axis_model")
    #expect(!parsed.actionItems.contains { item in
        item.title == "[" ||
        item.title == "{" ||
        item.title.contains("\"title\":") ||
        item.title.contains("\"owner\":") ||
        item.title.contains("\"dueDateText\":")
    })

    let firstAction = try #require(parsed.actionItems.first)
    #expect(firstAction.title == "报表改版：颜色标注修正（红色标风险/供应商自建，蓝色标安全/内网），加虚线区分  分类")
    #expect(firstAction.owner == "报表制作方（我）")
    #expect(firstAction.dueDateText == nil)
    #expect(parsed.decisions.count == 1)
    #expect(parsed.oneLineSummary == "确定报表颜色标注修正与虚线分类规范。")
}

@Test func v104UnescapedInnerQuotesInsideChineseJSONStringsParseCleanly() throws {
    let rawWithUnescapedInnerQuotes = """
    {
      "suggestedTitle": "供应链"红险蓝安"配色规范评审",
      "oneLineSummary": "确定报表"供应商自建"与"内网"颜色分类标准。",
      "tags": ["meeting", "报表改版"],
      "decisions": [
        {"summary": "统一采用"红险蓝安"配色规范", "rationale": "避免"自建"与"内网"混淆"}
      ],
      "actionItems": [
        {"title": "报表改版：将"供应商自建"标红、"内网"标蓝", "owner": "报表制作方（我）", "dueDateText": "本周五"}
      ],
      "topics": [
        {"title": "视觉规范", "keyPoints": ["区分"风险"与"安全"状态"], "openQuestions": []}
      ]
    }
    """

    let parsed = MeetingPromptBuilder.parseMinutesJSON(rawWithUnescapedInnerQuotes, modelUsed: "ClaudeAPI: axis_model")
    #expect(!parsed.oneLineSummary.hasPrefix("{"))
    #expect(parsed.oneLineSummary.contains("供应商自建"))
    #expect(parsed.oneLineSummary.contains("内网"))
    #expect(!parsed.actionItems.contains { item in
        item.title == "[" ||
        item.title == "{" ||
        item.title.contains("\"title\":") ||
        item.title.contains("\"owner\":") ||
        item.title.contains("\"dueDateText\":")
    })

    let decision = try #require(parsed.decisions.first)
    #expect(parsed.decisions.count == 1)
    #expect(decision.summary.contains("红险蓝安"))
    #expect(decision.summary.contains("配色规范"))

    let action = try #require(parsed.actionItems.first)
    #expect(parsed.actionItems.count == 1)
    #expect(action.title.contains("报表改版"))
    #expect(action.title.contains("供应商自建"))
    #expect(action.title.contains("标红"))
    #expect(action.title.contains("内网"))
    #expect(action.title.contains("标蓝"))
    #expect(action.owner == "报表制作方（我）")
    #expect(action.dueDateText == "本周五")
}

@Test func v104HealsAlreadySavedFragmentedJSONGarbageInDatabase() throws {
    let brokenMinutes = MeetingMinutes(
        oneLineSummary: "确定报表颜色标注修正与虚线分类规范。",
        decisions: [
            DecisionItem(summary: "红色标注风险与供应商自建，蓝色标注安全与内网", rationale: "降低视觉误判")
        ],
        actionItems: [
            ActionItem(title: "[", owner: "待认领"),
            ActionItem(title: "{", owner: "待认领"),
            ActionItem(title: "\"title\": \"报表改版：颜色标注修正（红色标风险/供应商自建，蓝色标安全/内网），加虚线区分  分类\",", owner: "待认领"),
            ActionItem(title: "\"owner\": \"报表制作方（我）\",", owner: "待认领"),
            ActionItem(title: "\"dueDateText\": null", owner: "待认领"),
            ActionItem(title: "}", owner: "待认领"),
            ActionItem(title: "]", owner: "待认领")
        ],
        modelUsed: "ClaudeAPI: axis_model"
    )

    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let encoded = try encoder.encode(brokenMinutes)

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let healed = try decoder.decode(MeetingMinutes.self, from: encoded)

    #expect(healed.actionItems.count == 1)
    let item = try #require(healed.actionItems.first)
    #expect(item.title == "报表改版：颜色标注修正（红色标风险/供应商自建，蓝色标安全/内网），加虚线区分  分类")
    #expect(item.owner == "报表制作方（我）")
    #expect(item.dueDateText == nil)
}

@Test func v104OneHourMeetingSplitsIntoRecordingPartsAndRunsSegmentedMapReduce() async throws {
    // 1. 构造 1 小时（3600s）、120 段发言、总字数约 14,000 字的模拟会议
    let totalSegments = 120
    let segments: [TranscriptSegment] = (0..<totalSegments).map { idx in
        let start = TimeInterval(idx * 30)
        let end = start + 25
        let speaker = (idx % 2 == 0) ? "ME" : "Speaker 1"
        let source: AudioTrackSource = (idx % 2 == 0) ? .microphone : .systemAudio
        let lateAnchor = (idx == 115) ? "特别议题：量子加密归档方案最终确认于第四季度上线。" : ""
        let body = "第\(idx + 1)段会议发言：围绕长音频滑窗转写、说话人分离稳定性、分段摘要提炼与跨段检索展开充分讨论，明确各业务模块在多轮压测下的内存边界、异常降级路径及端侧推理吞吐指标，确认关键里程碑与验收标准按期推进并落地。\(lateAnchor)"
        return TranscriptSegment(
            startTime: start,
            endTime: end,
            speakerID: speaker,
            text: body,
            source: source
        )
    }

    let totalChars = segments.reduce(0) { $0 + $1.text.count }
    #expect(totalChars >= 8_500)

    var record = MeetingRecord(
        title: "1小时全链路架构评审会",
        duration: 3_600,
        segments: segments
    )

    let parts = record.effectiveRecordingParts
    #expect(parts.count >= 4)

    var assignedIDs: [UUID] = []
    for part in parts {
        let partSegments = record.segments(in: part)
        #expect(!partSegments.isEmpty)
        assignedIDs.append(contentsOf: partSegments.map(\.id))
    }
    #expect(assignedIDs.count == totalSegments)
    #expect(Set(assignedIDs).count == totalSegments)

    // 验证 preservingExisting 可无损继承旧分段元数据
    var seededPart = parts[0]
    seededPart.audioFilePath = "/tmp/mock-part-1.wav"
    seededPart.segmentSummary = "已有分段摘要"
    let rebuiltParts = MeetingRecord.buildRecordingParts(
        from: segments,
        totalDuration: 3_600,
        preservingExisting: [seededPart]
    )
    #expect(rebuiltParts.count == parts.count)
    #expect(rebuiltParts[0].id == seededPart.id)
    #expect(rebuiltParts[0].audioFilePath == "/tmp/mock-part-1.wav")
    #expect(rebuiltParts[0].segmentSummary == "已有分段摘要")

    // 2. 验证即使本地 API 上下文窗口为 96,000，依然按录音分段自动触发 Map-Reduce
    let dbURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("one-hour-mr-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: dbURL) }
    let store = try MeetingStore(databaseURL: dbURL)
    let orchestrator = MeetingAgentOrchestrator(store: store)

    let largeWindowMockLLM = MockLLMEngine(contextWindowChars: 96_000) { req in
        if req.systemPrompt.contains("会议信息压缩助手") {
            return "- 分段核心纪要：已完成该时段关键议题确认与任务拆分。"
        }
        return """
        {
          "suggestedTitle": "1小时全链路架构评审会",
          "oneLineSummary": "完成 1 小时会议全量分段提炼并确认量子加密归档方案。",
          "tags": ["meeting", "架构评审"],
          "decisions": [{"summary": "采用10分钟滑窗与分段Map-Reduce", "rationale": "降低峰值内存并避免输出截断"}],
          "actionItems": [{"title": "完成1小时回归压测", "owner": "ME", "dueDateText": "本周五"}],
          "topics": [{"title": "长会议处理链路", "keyPoints": ["10分钟分窗转写", "分段纪要汇总"], "openQuestions": []}]
        }
        """
    }

    let (minutes, proposals, updatedParts) = try await orchestrator.generateMinutesWithParts(
        for: record,
        template: .standard,
        engine: largeWindowMockLLM
    )

    let callCount = await largeWindowMockLLM.callCount()
    #expect(callCount == parts.count + 1)
    #expect(updatedParts.count == parts.count)
    #expect(updatedParts.allSatisfy { !($0.segmentSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    #expect(minutes.oneLineSummary.contains("量子加密归档"))
    #expect(minutes.decisions.count == 1)
    #expect(proposals.count == 1)

    // 3. 验证跨 1 小时问答在较小上下文预算下能命中后段关键词而非只截断开头
    record.recordingParts = updatedParts
    record.minutes = minutes
    let smallQAMockLLM = MockLLMEngine(contextWindowChars: 2_800) { req in
        #expect(req.userPrompt.contains("量子加密归档"))
        return "在会议后半段明确确认了量子加密归档方案于第四季度上线。"
    }
    let qaResult = try await orchestrator.askAgent(
        question: "量子加密归档方案什么时候上线？",
        record: record,
        engine: smallQAMockLLM
    )
    #expect(qaResult.reply.contains("量子加密归档"))

    // 4. 3 秒合成音频验证 inspectDuration / load16kMonoWindow / export16kMonoSlice（零麦克风）
    let sampleRate = 16_000
    let threeSecSamples = (0..<(sampleRate * 3)).map { i in
        0.22 * sin(2 * Float.pi * 440 * Float(i) / Float(sampleRate))
    }
    let sourceWAV = FileManager.default.temporaryDirectory
        .appendingPathComponent("three-sec-src-\(UUID().uuidString).wav")
    let sliceWAV = FileManager.default.temporaryDirectory
        .appendingPathComponent("three-sec-slice-\(UUID().uuidString).wav")
    defer {
        try? FileManager.default.removeItem(at: sourceWAV)
        try? FileManager.default.removeItem(at: sliceWAV)
    }

    try AudioFileLoader.write16kMonoWAV(samples: threeSecSamples, to: sourceWAV)
    let inspectedDuration = try AudioFileLoader.inspectDuration(of: sourceWAV)
    #expect(abs(inspectedDuration - 3.0) < 0.02)

    let windowAudio = try AudioFileLoader.load16kMonoWindow(from: sourceWAV, startTime: 1.0, maxDuration: 1.5)
    #expect(abs(windowAudio.duration - 1.5) < 0.05)

    try AudioFileLoader.export16kMonoSlice(from: sourceWAV, startTime: 0.5, endTime: 2.0, to: sliceWAV)
    let sliceDuration = try AudioFileLoader.inspectDuration(of: sliceWAV)
    #expect(abs(sliceDuration - 1.5) < 0.05)
}
