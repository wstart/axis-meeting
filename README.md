<p align="center">
  <img src="Assets/AppIcon.png" width="128" height="128" alt="axis-meeting Icon" />
</p>

<h1 align="center">axis-meeting v1.0.4</h1>

<p align="center">
  MacBook 纯原生会议纪要 Agent（SwiftUI + Core Audio Process Tap + FluidAudio ANE + 本地/云端 OpenAI &amp; Claude Code API + MLX）
</p>

---

100% 纯 Swift 原生 macOS 应用，零 Python、零 Electron。支持本地双轨录音与低延迟实时语音转写，小屏自适应与悬浮迷你模式，大模型总结与问答同时兼容 **本地 API 服务（如 `127.0.0.1:1234` Claude Code / OpenAI 协议）、任意云端 OpenAI / Anthropic 兼容 API、以及内置 MLX 本地权重引擎**，一键导出标准 Markdown（`.md`）文档。

## 安装与上手

### 方式一：一键安装脚本（推荐，自动处理 Gatekeeper 签名）

```bash
# 直接从 GitHub 最新 Release 拉取并安装到 /Applications
curl -fsSL https://raw.githubusercontent.com/wstart/axis-meeting/main/scripts/install.sh | bash

# 或在本地源码构建后直接本地安装
./scripts/install.sh
```

脚本会自动检测本地 `dist/axis-meeting.app` 或从 GitHub 最新 Release 下载 `axis-meeting-*-macOS-arm64.zip`，安装到 `/Applications/axis-meeting.app`，执行 `xattr -cr` 清除隔离属性、校验签名并启动应用。

### 方式二：DMG 拖拽安装

1. 前往 Releases 下载 `axis-meeting-v1.0.4-macOS-arm64.dmg`。
2. 双击打开 DMG，将 `axis-meeting.app` 拖入 `Applications` 文件夹。
3. 首次打开若系统提示无法验证开发者，在终端执行一次：
   ```bash
   xattr -cr /Applications/axis-meeting.app
   ```

> **旧版无损升级**：如果你此前使用过 `MeetingAgent`，首次启动 `axis-meeting` 时会自动迁移 `meetings.sqlite`（含 WAL/SHM）、`Audio` 录音目录、默认导出目录及原有的 API 配置（`UserDefaults`）。

---

## v1.0.4 更新亮点

- **残缺 JSON 容错抢救与碎片乱码自愈**：支持超长会议截断 JSON 自动闭合修复、字符串内未转义双引号容错抢救、彻底杜绝残缺 JSON 跌落 Markdown 产生逐行乱码，并支持已存碎片乱码记录打开即自愈。
- **全兼容多格式结构化纪要解析**：统一兼容外层包装、别名字段、字符串数组、未闭合 `<think>` 思考隔离、字符串内裸换行 JSON，以及中文 Markdown / 多句纯文本自动归类拆解，并对历史异常记录提供自愈还原。
- **流式可视化提炼看板**：生成纪要期间实时呈现思考状态、拟定标题、摘要及决策/待办/议题条目计数，不再直接暴露原始 JSON 文本。
- **4 宫格交互筛选与全量原地交互**：支持议题、决策、待办与待确认问题 4 宫格快速筛选，并支持全部条目的原地编辑、状态切换与增删操作。

---

## 核心特性

### 1. 小屏自适应布局与悬浮迷你模式
- **小屏自适应**：针对 13/14 寸 MacBook 及半屏分屏场景优化栏宽与折叠面板，信息密度清晰不遮挡。
- **悬浮迷你模式**：会中可切换至紧凑置顶浮窗，随时掌控录音时长、音量电平、暂停/继续与一键打点，不干扰屏幕共享与主工作流。

### 2. 流式防丢双轨采集 + 低延迟实时转录
- **免虚拟声卡双轨采集**：`AVAudioEngine`（麦克风/我）+ `Core Audio Process Tap`（系统音频/对方，自动绑定系统输出时钟源）。
- **边录边流式落盘 (`StreamingWAVWriter`)**：录音全程流式写入磁盘，2 小时会议内存恒定 `< 5 MB`，意外退出不丢录音。
- **低延迟实时转录与会中打点**：支持茶歇暂停恢复、一键 `⭐` 关键时刻打点、会中随手记（自动高优注入大模型 Prompt）及 ANE 低延迟滚动字幕。

### 3. 离线语音转写、说话人分离与听音跳播校对
- **FluidAudio (CoreML ANE)**：SenseVoiceSmall（FP16，中英混杂准确，实测热加载转写 7 秒音频仅 `0.26s`）+ Pyannote 离线说话人分离；内置 `hfd` (`hf-mirror` + `aria2c` 8 线程) 一键高速下载。
- **Apple SpeechAnalyzer (macOS 26 原生)**：系统内置零下载转写备选。
- **内嵌回放与原地校对**：支持 `1.0x~2.0x` 倍速播放、点击任意逐字稿时间轴直接跳播、双击原地改字、切换说话人归属、标星过滤、页内关键词高亮搜索及段落合并/删除。

### 4. 本地 `127.0.0.1:1234` / 云端双协议 API + 内置 MLX 引擎
- **直连本地或云端大模型 API (`CompatibleAPILLMEngine`)**：
  - 原生兼容 **Claude Code / Anthropic Messages API**（例如默认直连 `ANTHROPIC_BASE_URL=http://127.0.0.1:1234`、`ANTHROPIC_AUTH_TOKEN=dummy`、`ANTHROPIC_MODEL=axis_model`）与 **OpenAI Chat Completions API**（例如 `http://127.0.0.1:1234/v1` + `axis_model`，或随时切换至 OpenAI / Claude / DeepSeek / 智谱等任意云端兼容 API）。
  - 支持在「设置」中一键套用预设、**配置开启/关闭深度思考（`Think` 开关，兼容双协议且对不支持字段的模型自动无缝降级）**、自动从 `/v1/models` 拉取模型列表、一键测试连通性与耗时、以及 SSE 流式生成与普通 JSON 自动降级兼容。
- **内置 MLX 离线引擎 + ModelScope 零拷贝高速下载**：支持直接粘贴 ModelScope URL 高速拉取 MLX 权重，并支持随时中止长任务与一键释放显存。
- **跨会议知识库与工具审批**：原生 `SQLite3 + FTS5` 索引列毫秒级跨会检索；支持一键批量批准行动项并通过 `EventKit` 写入系统「提醒事项」与「日历」。

### 5. 原生 Markdown（`.md`）双模预览与导出联动
- 顶栏直切 4 套导出模板（常规 / 技术评审 / 1-on-1 / 极简），支持 **「富文本排版预览 / 源码微调」** 双模式。
- 支持拖拽多音频文件排队导入、一键批量导出全部会议 `.md`（默认导出至 `~/Documents/axis-meeting-notes`），以及一键调起默认编辑器（如 Obsidian）打开文档。

## 全键盘快捷键（`会议操作` 菜单）

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘R` | 开始 / 停止录音 |
| `⌘⇧P` | 暂停 / 继续录音 |
| `⌘B` | 添加重点打点 |
| `⌘O` | 导入本地音频（支持多选 / 窗口拖拽） |
| `⌘G` | 生成 / 重新生成离线纪要 |
| `⌘E` / `⌘⇧E` | 导出当前会议 `.md` / 批量导出全部 `.md` |
| `⌘⇧C` | 复制 Markdown 到剪贴板 |
| `⌘1` / `⌘2` / `⌘3` | 切换「结构化纪要 / Markdown 预览 / Agent 问答」标签 |

## 编译与打包

```bash
# 1. 运行纯离线单元测试（不调用麦克风）
swift test

# 2. 编译包含 MLX Metal Shaders 与图标的 Release 原生 .app
./scripts/bundle_app.sh Release

# 3. 构建可分发的 DMG 与 ZIP（输出至 dist/）
./scripts/package_dmg.sh

# 4. 本地一键安装到 /Applications 并启动
./scripts/install.sh

# 或直接从 dist 运行
open dist/axis-meeting.app
```
