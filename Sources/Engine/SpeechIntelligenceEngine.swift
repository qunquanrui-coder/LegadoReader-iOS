import Foundation
import Combine
import Security

// MARK: - Keychain Secret Storage (For Custom TTS API Keys & WebDAV Passwords)
public enum KeychainSecretStore {
    private static let service = "com.qunquanrui.LegadoReader.secrets"

    public static func save(_ secret: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        guard !secret.isEmpty else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let data = Data(secret.utf8)
        let updateFields: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateFields as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            SecItemDelete(query as CFDictionary)
        }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    public static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 5-Archetype Theatre Character System
public enum SpeechCharacterArchetype: String, Codable, CaseIterable {
    case narration
    case maleYoung
    case femaleYoung
    case elder
    case coldVillain

    public var badgeTitle: String {
        switch self {
        case .narration: return "旁白"
        case .maleYoung: return "男声 · 青年"
        case .femaleYoung: return "女声 · 少女"
        case .elder: return "前辈 · 沉稳"
        case .coldVillain: return "冷峻 · 威严"
        }
    }

    public var pitchOffsetHz: Int {
        switch self {
        case .narration: return 0
        case .maleYoung: return 2
        case .femaleYoung: return 3
        case .elder: return -7
        case .coldVillain: return -5
        }
    }

    public var rateOffsetPercent: Int {
        switch self {
        case .narration: return 0
        case .maleYoung: return 2
        case .femaleYoung: return 2
        case .elder: return -8
        case .coldVillain: return -5
        }
    }

    public var speechRole: NovelSpeechRole {
        switch self {
        case .narration: return .narration
        case .femaleYoung: return .femaleDialogue
        case .maleYoung, .elder, .coldVillain: return .maleDialogue
        }
    }

    public func resolveVoice(primary: NeuralVoiceActor) -> NeuralVoiceActor {
        let cast = DramaVoiceCast.resolve(primary: primary)
        switch self {
        case .narration: return cast.narrator
        case .maleYoung: return cast.maleDialogue
        case .femaleYoung: return cast.femaleDialogue
        case .elder: return primary == .yunyang ? .yunjian : .yunyang
        case .coldVillain: return primary == .yunjhe ? .yunjian : .yunjhe
        }
    }
}

public struct BookVoiceBinding: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var bookTitle: String
    public var characterName: String
    public var actorRawValue: String

    public init(id: String = UUID().uuidString, bookTitle: String, characterName: String, actor: NeuralVoiceActor) {
        self.id = id
        self.bookTitle = bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.characterName = characterName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.actorRawValue = actor.rawValue
    }

    public var actor: NeuralVoiceActor {
        NeuralVoiceActor(rawValue: actorRawValue) ?? .yunxi
    }
}

public struct TTSPronunciationRule: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var source: String
    public var replacement: String
    public var bookScope: String?
    public var isEnabled: Bool

    public init(id: String = UUID().uuidString, source: String, replacement: String, bookScope: String? = nil, isEnabled: Bool = true) {
        self.id = id
        self.source = source
        self.replacement = replacement
        self.bookScope = bookScope
        self.isEnabled = isEnabled
    }
}

public enum SleepTimerMode: Equatable {
    case off
    case minutes(Int)
    case endOfChapter

    public var shortLabel: String {
        switch self {
        case .off: return "定时"
        case .minutes(let m): return "\(m)分"
        case .endOfChapter: return "本章停"
        }
    }

    /// Computes smooth 30-second audio volume ramp factor (1.0 -> 0.06) during final countdown.
    public static func fadeOutVolume(remainingSeconds: TimeInterval, fadeWindow: TimeInterval = 30.0) -> Float {
        guard remainingSeconds < fadeWindow else { return 1.0 }
        let clamped = max(0, min(fadeWindow, remainingSeconds))
        let ratio = Float(clamped / fadeWindow)
        return max(0.06, min(1.0, 0.06 + 0.94 * ratio))
    }
}

// MARK: - Custom Online AI / Legado HttpTTS Configuration
public struct CustomHTTPTTSConfig: Codable, Equatable {
    public enum Mode: String, Codable, CaseIterable {
        case disabled = "builtin"
        case localOnly = "local"
        case openAICompatible = "openai"
        case legadoHttpTemplate = "legado"

        public var title: String {
            switch self {
            case .disabled: return "内置微软神经网络（在线）"
            case .localOnly: return "仅本机系统语音（离线）"
            case .openAICompatible: return "OpenAI 兼容语音 API"
            case .legadoHttpTemplate: return "Legado HttpTTS 模板"
            }
        }
    }

    public var mode: Mode = .disabled
    public var endpointURL: String = "https://api.siliconflow.cn/v1/audio/speech"
    public var model: String = "FunAudioLLM/CosyVoice2-0.5B"
    public var voiceName: String = "FunAudioLLM/CosyVoice2-0.5B:alex"
    public var urlTemplate: String = ""

    public init(
        mode: Mode = .disabled,
        endpointURL: String = "https://api.siliconflow.cn/v1/audio/speech",
        model: String = "FunAudioLLM/CosyVoice2-0.5B",
        voiceName: String = "FunAudioLLM/CosyVoice2-0.5B:alex",
        urlTemplate: String = ""
    ) {
        self.mode = mode
        self.endpointURL = endpointURL
        self.model = model
        self.voiceName = voiceName
        self.urlTemplate = urlTemplate
    }
}

// MARK: - Intelligent Speech Plan & Chapter-Level Character Dialogue Memory
public struct IntelligentSpeechPlan: Equatable {
    public let turns: [ExpressiveVoiceTurn]
    public let speakerLabel: String
    public let primaryArchetype: SpeechCharacterArchetype
}

/// Remembers character names, inferred vocal archetypes, and recent dialogue participants across paragraphs
/// within a chapter so unattributed consecutive dialogue turns alternate naturally instead of collapsing into one voice.
public final class ChapterDialogueMemory {
    private var characterArchetypes: [String: SpeechCharacterArchetype] = [:]
    private var recentSpeakers: [(name: String?, archetype: SpeechCharacterArchetype)] = []
    private var lastDialogueArchetype: SpeechCharacterArchetype? = nil

    private static let elderCues = ["老夫", "老者", "老头", "老祖", "长老", "前辈", "老先生", "老道", "老僧", "老秀才", "老妇", "婆婆", "老身", "太上长老", "苍老", "白发"]
    private static let villainCues = ["冷笑", "森然", "阴恻恻", "阴冷", "本座", "魔头", "魔尊", "煞气", "狞笑", "残忍", "幽幽冷笑", "桀桀", "杀意凛然"]
    private static let innerMonologueCues = ["心里想", "心中暗道", "暗道", "心想", "心中默念", "暗忖", "心念一动", "暗自嘀咕", "心下暗惊", "心中自语"]
    private static let nonNamePrefixes: Set<String> = [
        "此时", "此刻", "突然", "忽然", "随即", "随后", "众人", "大家", "只见", "这时", "同时",
        "于是", "接着", "然后", "不过", "但是", "然而", "其实", "果然", "原来", "只是", "心中",
        "眼里", "脸上", "嘴角", "声音", "语气", "话音", "空气", "天地", "四周", "旁边", "身后",
        "白发", "黑衣", "青衣", "红衣", "锦衣", "一个", "那名", "这位", "那位", "此人"
    ]
    private static let dialogueVerbs = [
        "冷冷笑道", "微微笑道", "轻轻笑道", "淡淡笑道", "微微一笑道", "沉声说道", "轻声说道", "低声说道",
        "冷声说道", "柔声说道", "娇声说道", "朗声说道", "开口说道", "一笑道",
        "沉声道", "轻声道", "低声道", "冷声道", "柔声道", "娇声道", "朗声道", "惊呼道", "开口道",
        "冷笑道", "微笑道", "轻笑道", "大笑道", "苦笑道", "淡笑道", "怒喝道", "大喝道", "厉喝道",
        "说道", "笑道", "喝道", "叹道", "问道", "答道", "怒道", "喊道", "叫道", "哼道", "回道",
        "道", "说", "笑", "问", "喊", "喝"
    ]
    private static let dialogueAdverbs = [
        "微微", "轻轻", "冷冷", "缓缓", "淡淡", "急忙", "连忙", "不禁", "不由", "突然", "猛地",
        "沉声", "轻声", "低声", "冷声", "柔声", "娇声", "朗声", "开口", "冷笑", "微笑", "轻笑",
        "大笑", "苦笑", "淡笑", "怒喝", "大喝", "厉喝", "摇头", "点头", "皱眉", "蹙眉", "咬牙",
        "转身", "抬头", "低头", "起身", "迈步", "挥手", "摆手", "冷哼", "一叹", "叹息", "轻叹"
    ]

    public init() {}

    public func snapshot() -> ChapterDialogueMemory {
        let copy = ChapterDialogueMemory()
        copy.characterArchetypes = self.characterArchetypes
        copy.recentSpeakers = self.recentSpeakers
        copy.lastDialogueArchetype = self.lastDialogueArchetype
        return copy
    }

    public func reset() {
        characterArchetypes.removeAll()
        recentSpeakers.removeAll()
        lastDialogueArchetype = nil
    }

    public func extractSpeakerName(preceding: String, following: String) -> String? {
        let pre = preceding.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pre.isEmpty {
            // Take the last clause right before the opening quote
            let lastClause = pre.split(whereSeparator: { "，。！？；：、\n".contains($0) }).last.map(String.init) ?? pre
            var stem = lastClause.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,、 \t"))
            var matchedVerb = false
            for verb in Self.dialogueVerbs where stem.hasSuffix(verb) {
                stem.removeLast(verb.count)
                matchedVerb = true
                break
            }
            if matchedVerb {
                var stripped = true
                while stripped {
                    stripped = false
                    for adv in Self.dialogueAdverbs where stem.hasSuffix(adv) {
                        stem.removeLast(adv.count)
                        stripped = true
                        break
                    }
                }
                if let name = Self.trailingChineseName(in: stem) {
                    return name
                }
            }
        }
        let post = following.trimmingCharacters(in: .whitespacesAndNewlines)
        if !post.isEmpty {
            let firstClause = post.split(whereSeparator: { "，。！？；：、\n".contains($0) }).first.map(String.init) ?? post
            for verb in Self.dialogueVerbs {
                if let range = firstClause.range(of: verb) {
                    var stem = String(firstClause[..<range.lowerBound])
                    var stripped = true
                    while stripped {
                        stripped = false
                        for adv in Self.dialogueAdverbs where stem.hasSuffix(adv) {
                            stem.removeLast(adv.count)
                            stripped = true
                            break
                        }
                    }
                    if let name = Self.trailingChineseName(in: stem) {
                        return name
                    }
                    break
                }
            }
        }
        return nil
    }

    private static func trailingChineseName(in text: String) -> String? {
        let chars = Array(text)
        var end = chars.count
        while end > 0 && !isCJK(chars[end - 1]) { end -= 1 }
        var start = end
        while start > 0 && isCJK(chars[start - 1]) { start -= 1 }
        let run = String(chars[start..<end])
        guard run.count >= 2 else { return nil }
        // Prefer 2-3 char names, or up to 4 if exact short run
        let candidate: String
        if run.count <= 4 {
            candidate = run
        } else {
            candidate = String(run.suffix(3))
        }
        // Strip leading non-name modifiers if a 4-char run starts with e.g. "白发老祖" -> "老祖"
        if candidate.count == 4 {
            let prefix2 = String(candidate.prefix(2))
            if nonNamePrefixes.contains(prefix2) {
                let tail2 = String(candidate.suffix(2))
                return nonNamePrefixes.contains(tail2) ? nil : tail2
            }
        }
        guard !nonNamePrefixes.contains(candidate) else { return nil }
        return candidate
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return scalar.value >= 0x4E00 && scalar.value <= 0x9FFF
    }

    public func plan(
        paragraph: String,
        primaryVoice: NeuralVoiceActor,
        style: SpeechExpressiveStyle,
        bookTitle: String = "",
        bindings: [BookVoiceBinding] = [],
        isChapterHeader: Bool = false
    ) -> IntelligentSpeechPlan {
        let clean = paragraph
            .replacingOccurrences(of: "　", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return IntelligentSpeechPlan(turns: [], speakerLabel: "旁白", primaryArchetype: .narration)
        }

        if style == .flat {
            let pause = isChapterHeader ? 650 : 220
            let seg = ExpressiveProsodySegment(
                text: clean,
                role: .narration,
                emotion: .neutral,
                pitchHz: 0,
                rateDeltaPercent: isChapterHeader ? -8 : 0,
                volumeDeltaPercent: 0,
                pauseAfterMs: pause
            )
            return IntelligentSpeechPlan(
                turns: [ExpressiveVoiceTurn(voice: primaryVoice, segments: [seg])],
                speakerLabel: primaryVoice.shortName,
                primaryArchetype: .narration
            )
        }

        if isChapterHeader {
            let seg = ExpressiveProsodySegment(
                text: clean,
                role: .narration,
                emotion: .neutral,
                pitchHz: -2,
                rateDeltaPercent: -10,
                volumeDeltaPercent: 0,
                pauseAfterMs: 680
            )
            let narrator = DramaVoiceCast.resolve(primary: primaryVoice).narrator
            return IntelligentSpeechPlan(
                turns: [ExpressiveVoiceTurn(voice: narrator, segments: [seg])],
                speakerLabel: "章首报幕",
                primaryArchetype: .narration
            )
        }

        let spans = splitQuotedSpans(clean)
        // Prioritize exact book-specific bindings over global (empty bookTitle) bindings
        var bookBindings: [String: NeuralVoiceActor] = [:]
        for b in bindings where b.bookTitle.isEmpty {
            bookBindings[b.characterName] = b.actor
        }
        let trimmedBook = bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBook.isEmpty {
            for b in bindings where b.bookTitle == trimmedBook {
                bookBindings[b.characterName] = b.actor
            }
        }

        var turns: [ExpressiveVoiceTurn] = []
        var dominantLabel = "旁白"
        var dominantArchetype: SpeechCharacterArchetype = .narration

        for idx in spans.indices {
            let span = spans[idx]
            let prevText = idx > 0 && !spans[idx - 1].isQuoted ? spans[idx - 1].text : ""
            let nextText = idx + 1 < spans.count && !spans[idx + 1].isQuoted ? spans[idx + 1].text : ""
            let combinedContext = prevText + " " + nextText

            let isInnerMonologue = !span.isQuoted && Self.innerMonologueCues.contains(where: { span.text.contains($0) })
                || (span.isQuoted && Self.innerMonologueCues.contains(where: { prevText.suffix(14).contains($0) }))

            var targetVoice: NeuralVoiceActor
            var archetype: SpeechCharacterArchetype = .narration

            if span.isQuoted {
                let speakerName = extractSpeakerName(preceding: prevText, following: nextText)
                archetype = resolveDialogueArchetype(
                    quote: span.text,
                    prev: prevText,
                    next: nextText,
                    speakerName: speakerName,
                    primaryVoice: primaryVoice
                )
                if let name = speakerName {
                    characterArchetypes[name] = archetype
                    recordSpeaker(name: name, archetype: archetype)
                    dominantLabel = "\(archetype.badgeTitle.components(separatedBy: " · ").first ?? "角色") · \(name)"
                } else {
                    recordSpeaker(name: nil, archetype: archetype)
                    dominantLabel = archetype.badgeTitle
                }
                dominantArchetype = archetype

                if style == .multiRoleDrama {
                    if let name = speakerName, let boundVoice = bookBindings[name] {
                        targetVoice = boundVoice
                    } else {
                        targetVoice = archetype.resolveVoice(primary: primaryVoice)
                    }
                } else {
                    targetVoice = primaryVoice
                }
            } else {
                archetype = .narration
                targetVoice = style == .multiRoleDrama
                    ? DramaVoiceCast.resolve(primary: primaryVoice).narrator
                    : primaryVoice
            }

            let clauses = splitClauses(span.text)
            var segments: [ExpressiveProsodySegment] = []
            for (cIdx, clause) in clauses.enumerated() {
                let emotion = isInnerMonologue
                    ? .somberOrWhisper
                    : NovelEmotionAnalyzer.detectEmotion(clause: clause, attributionContext: combinedContext)
                let base = NovelEmotionAnalyzer.prosodySegment(text: clause, role: archetype.speechRole, emotion: emotion)
                let pitch = max(-15, min(15, base.pitchHz + (isInnerMonologue ? -3 : archetype.pitchOffsetHz)))
                let rate = max(-40, min(60, base.rateDeltaPercent + (isInnerMonologue ? -6 : archetype.rateOffsetPercent)))
                let vol = max(-20, min(20, base.volumeDeltaPercent + (isInnerMonologue ? -8 : 0)))
                let isLastClause = (cIdx == clauses.count - 1)
                let pauseMs = naturalPauseMs(for: clause, isSpanEnd: isLastClause, isParagraphEnd: isLastClause && idx == spans.count - 1)
                segments.append(
                    ExpressiveProsodySegment(
                        text: clause,
                        role: archetype.speechRole,
                        emotion: emotion,
                        pitchHz: pitch,
                        rateDeltaPercent: rate,
                        volumeDeltaPercent: vol,
                        pauseAfterMs: pauseMs
                    )
                )
            }

            guard !segments.isEmpty else { continue }
            if let last = turns.last, last.voice == targetVoice {
                turns[turns.count - 1] = ExpressiveVoiceTurn(voice: targetVoice, segments: last.segments + segments)
            } else {
                turns.append(ExpressiveVoiceTurn(voice: targetVoice, segments: segments))
            }
        }

        if turns.count > 6 {
            let fallback = ExpressiveSpeechPlanner.plan(paragraph: clean, primaryVoice: primaryVoice, style: .emotionalSingleVoice)
            return IntelligentSpeechPlan(turns: fallback, speakerLabel: dominantLabel, primaryArchetype: dominantArchetype)
        }
        return IntelligentSpeechPlan(turns: turns, speakerLabel: dominantLabel, primaryArchetype: dominantArchetype)
    }

    private func resolveDialogueArchetype(
        quote: String,
        prev: String,
        next: String,
        speakerName: String?,
        primaryVoice: NeuralVoiceActor
    ) -> SpeechCharacterArchetype {
        let context = quote + " " + String(prev.suffix(30)) + " " + String(next.prefix(20))

        // 1. Explicit elder / villain vocal cues
        if Self.elderCues.contains(where: { context.contains($0) }) {
            return .elder
        }
        if Self.villainCues.contains(where: { context.contains($0) }) {
            return .coldVillain
        }

        // 2. Previously remembered character archetype in this chapter
        if let name = speakerName, let known = characterArchetypes[name] {
            return known
        }

        // 3. Explicit female / male cues in current paragraph
        let preWindow = String(prev.suffix(34))
        let postWindow = String(next.prefix(24))
        let hasExplicitCue = !preWindow.isEmpty || !postWindow.isEmpty || quote.contains("小女子") || quote.contains("本姑娘") || quote.contains("老夫") || quote.contains("在下")
        if hasExplicitCue {
            // Check if speaker name itself has strong feminine markers
            if let name = speakerName, ["儿", "雪", "瑶", "嫣", "婉", "灵", "月", "霜", "萱", "璃", "仙", "妮"].contains(where: { name.hasSuffix($0) }) {
                return .femaleYoung
            }
            let explicitFemaleCues = ["她", "少女", "姑娘", "仙子", "师姐", "师妹", "夫人", "小姐", "女孩", "女子", "娇声", "柔声", "小女子", "本姑娘"]
            let explicitMaleCues = ["他", "少年", "公子", "师兄", "师弟", "男子", "大汉", "青年", "朗声", "沉声", "在下"]
            let cueText = preWindow + " " + postWindow + " " + quote
            if explicitFemaleCues.contains(where: { cueText.contains($0) }) {
                return .femaleYoung
            }
            if explicitMaleCues.contains(where: { cueText.contains($0) }) {
                return .maleYoung
            }
        }

        // 4. Unattributed consecutive dialogue turn -> alternate between recent A/B participants!
        if let last = lastDialogueArchetype {
            if let alternate = recentSpeakers.reversed().first(where: { $0.archetype != last })?.archetype {
                return alternate
            }
            return last == .maleYoung ? .femaleYoung : .maleYoung
        }

        return primaryVoice.isFemale ? .femaleYoung : .maleYoung
    }

    private func recordSpeaker(name: String?, archetype: SpeechCharacterArchetype) {
        lastDialogueArchetype = archetype
        recentSpeakers.append((name, archetype))
        if recentSpeakers.count > 8 {
            recentSpeakers.removeFirst(recentSpeakers.count - 8)
        }
    }

    private func naturalPauseMs(for clause: String, isSpanEnd: Bool, isParagraphEnd: Bool) -> Int {
        if isParagraphEnd { return 360 }
        if clause.hasSuffix("……") || clause.hasSuffix("...") || clause.hasSuffix("…") { return 400 }
        if clause.hasSuffix("。") || clause.hasSuffix("！") || clause.hasSuffix("？") || clause.hasSuffix("!”") || clause.hasSuffix("？”") || clause.hasSuffix("。”") {
            return isSpanEnd ? 280 : 220
        }
        return isSpanEnd ? 180 : 0
    }

    private struct RawSpan {
        let text: String
        let isQuoted: Bool
    }

    private func splitQuotedSpans(_ text: String) -> [RawSpan] {
        var spans: [RawSpan] = []
        var buffer = ""
        var inQuote = false
        var expectedClose: Character? = nil

        for ch in text {
            if !inQuote {
                if ch == "“" || ch == "「" || ch == "『" {
                    let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { spans.append(RawSpan(text: trimmed, isQuoted: false)) }
                    buffer = String(ch)
                    inQuote = true
                    expectedClose = (ch == "“") ? "”" : (ch == "「" ? "」" : "』")
                } else {
                    buffer.append(ch)
                }
            } else {
                buffer.append(ch)
                if ch == expectedClose {
                    let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { spans.append(RawSpan(text: trimmed, isQuoted: true)) }
                    buffer = ""
                    inQuote = false
                    expectedClose = nil
                }
            }
        }
        let remainder = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty {
            spans.append(RawSpan(text: remainder, isQuoted: inQuote))
        }
        return spans
    }

    private func splitClauses(_ text: String) -> [String] {
        var clauses: [String] = []
        var current = ""
        let breakers: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "…"]
        for ch in text {
            current.append(ch)
            if breakers.contains(ch), current.count >= 6 {
                let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { clauses.append(t) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            if tail.count <= 2, let last = clauses.last {
                clauses[clauses.count - 1] = last + tail
            } else {
                clauses.append(tail)
            }
        }
        return clauses
    }
}

// MARK: - Pronunciation Dictionary, Voice Bindings & Custom TTS Persistence Store
public final class SpeechIntelligenceStore: ObservableObject, @unchecked Sendable {
    public static let shared = SpeechIntelligenceStore()

    private static let persistenceLock = NSLock()
    private let lock = NSLock()
    private let defaults: UserDefaults
    private let rulesKey: String
    private let bindingsKey: String
    private let customTTSKey: String
    private let fadeOutKey: String
    private let skipDividerKey: String
    private let apiKeyAccount = "custom_tts_api_key"
    private let legadoTokenAccount = "custom_tts_legado_token"

    private var cachedRules: [TTSPronunciationRule] = []
    private var cachedBindings: [BookVoiceBinding] = []
    private var cachedCustomConfig: CustomHTTPTTSConfig = CustomHTTPTTSConfig()
    private var cachedFadeOut: Bool = true
    private var cachedSkipDividers: Bool = true
    private var cachedRevision: Int = 1

    @Published public var pronunciationRules: [TTSPronunciationRule] {
        didSet {
            lock.lock()
            cachedRules = pronunciationRules
            cachedRevision += 1
            if let data = try? JSONEncoder().encode(pronunciationRules) {
                defaults.set(data, forKey: rulesKey)
            }
            lock.unlock()
        }
    }

    @Published public var voiceBindings: [BookVoiceBinding] {
        didSet {
            lock.lock()
            cachedBindings = voiceBindings
            cachedRevision += 1
            if let data = try? JSONEncoder().encode(voiceBindings) {
                defaults.set(data, forKey: bindingsKey)
            }
            lock.unlock()
        }
    }

    @Published public var customTTSConfig: CustomHTTPTTSConfig {
        didSet {
            lock.lock()
            cachedCustomConfig = customTTSConfig
            cachedRevision += 1
            if let data = try? JSONEncoder().encode(customTTSConfig) {
                defaults.set(data, forKey: customTTSKey)
            }
            lock.unlock()
        }
    }

    @Published public var sleepFadeOutEnabled: Bool {
        didSet {
            lock.lock()
            cachedFadeOut = sleepFadeOutEnabled
            defaults.set(sleepFadeOutEnabled, forKey: fadeOutKey)
            lock.unlock()
        }
    }

    @Published public var autoSkipDividers: Bool {
        didSet {
            lock.lock()
            cachedSkipDividers = autoSkipDividers
            cachedRevision += 1
            defaults.set(autoSkipDividers, forKey: skipDividerKey)
            lock.unlock()
        }
    }

    /// Built-in high-frequency Chinese web-novel heteronym & xianxia pronunciation corrections.
    public static let builtInPronunciationRules: [TTSPronunciationRule] = [
        TTSPronunciationRule(id: "tts.builtin.1", source: "重瞳", replacement: "虫瞳"),
        TTSPronunciationRule(id: "tts.builtin.2", source: "长老", replacement: "掌老"),
        TTSPronunciationRule(id: "tts.builtin.3", source: "道行", replacement: "道恒"),
        TTSPronunciationRule(id: "tts.builtin.4", source: "剑冢", replacement: "剑肿"),
        TTSPronunciationRule(id: "tts.builtin.5", source: "秘境", replacement: "密境"),
        TTSPronunciationRule(id: "tts.builtin.6", source: "煞气", replacement: "杀气"),
        TTSPronunciationRule(id: "tts.builtin.7", source: "灵柩", replacement: "灵救"),
        TTSPronunciationRule(id: "tts.builtin.8", source: "傀儡", replacement: "奎垒")
    ]

    public init(
        defaults: UserDefaults = .standard,
        rulesKey: String = "LegadoReader_TTSPronunciation_v5",
        bindingsKey: String = "LegadoReader_TTSBindings_v5",
        customTTSKey: String = "LegadoReader_CustomTTS_v5",
        fadeOutKey: String = "LegadoReader_TTSFadeOut_v5",
        skipDividerKey: String = "LegadoReader_TTSSkipDividers_v5"
    ) {
        self.defaults = defaults
        self.rulesKey = rulesKey
        self.bindingsKey = bindingsKey
        self.customTTSKey = customTTSKey
        self.fadeOutKey = fadeOutKey
        self.skipDividerKey = skipDividerKey

        let loadedRules: [TTSPronunciationRule]
        if let data = defaults.data(forKey: rulesKey),
           let decoded = try? JSONDecoder().decode([TTSPronunciationRule].self, from: data) {
            loadedRules = decoded
        } else {
            loadedRules = Self.builtInPronunciationRules
        }

        let loadedBindings: [BookVoiceBinding]
        if let data = defaults.data(forKey: bindingsKey),
           let decoded = try? JSONDecoder().decode([BookVoiceBinding].self, from: data) {
            loadedBindings = decoded
        } else {
            loadedBindings = []
        }

        let loadedConfig: CustomHTTPTTSConfig
        if let data = defaults.data(forKey: customTTSKey),
           let decoded = try? JSONDecoder().decode(CustomHTTPTTSConfig.self, from: data) {
            loadedConfig = decoded
        } else {
            loadedConfig = CustomHTTPTTSConfig()
        }

        let fade = defaults.object(forKey: fadeOutKey) as? Bool ?? true
        let skip = defaults.object(forKey: skipDividerKey) as? Bool ?? true

        self.cachedRules = loadedRules
        self.cachedBindings = loadedBindings
        self.cachedCustomConfig = loadedConfig
        self.cachedFadeOut = fade
        self.cachedSkipDividers = skip

        self.pronunciationRules = loadedRules
        self.voiceBindings = loadedBindings
        self.customTTSConfig = loadedConfig
        self.sleepFadeOutEnabled = fade
        self.autoSkipDividers = skip
    }

    public func apiKeyAccount(for mode: CustomHTTPTTSConfig.Mode) -> String {
        switch mode {
        case .legadoHttpTemplate:
            return legadoTokenAccount
        default:
            return apiKeyAccount
        }
    }

    public func saveCustomAPIKey(_ key: String, for mode: CustomHTTPTTSConfig.Mode) {
        KeychainSecretStore.save(key.trimmingCharacters(in: .whitespacesAndNewlines), account: apiKeyAccount(for: mode))
        lock.lock()
        cachedRevision += 1
        lock.unlock()
    }

    public func loadCustomAPIKey(for mode: CustomHTTPTTSConfig.Mode) -> String {
        KeychainSecretStore.load(account: apiKeyAccount(for: mode)) ?? ""
    }

    public func saveCustomAPIKey(_ key: String) {
        saveCustomAPIKey(key, for: customConfigSnapshot().mode)
    }

    public func loadCustomAPIKey() -> String {
        loadCustomAPIKey(for: customConfigSnapshot().mode)
    }

    public func configRevisionSnapshot() -> Int {
        lock.lock(); defer { lock.unlock() }
        return cachedRevision
    }

    public func activeBindingsSnapshot() -> [BookVoiceBinding] {
        lock.lock(); defer { lock.unlock() }
        return cachedBindings
    }

    public func customConfigSnapshot() -> CustomHTTPTTSConfig {
        lock.lock(); defer { lock.unlock() }
        return cachedCustomConfig
    }

    public func isFadeOutEnabledSnapshot() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cachedFadeOut
    }

    /// Applies enabled global & book-scoped pronunciation corrections before speech synthesis.
    public func applyPronunciation(_ text: String, bookTitle: String? = nil) -> String {
        guard !text.isEmpty else { return text }
        lock.lock()
        let rules = cachedRules.filter(\.isEnabled)
        lock.unlock()
        var output = text
        for rule in rules where !rule.source.isEmpty {
            if let scope = rule.bookScope?.trimmingCharacters(in: .whitespacesAndNewlines), !scope.isEmpty {
                guard let bt = bookTitle, bt.localizedCaseInsensitiveContains(scope) else { continue }
            }
            output = output.replacingOccurrences(of: rule.source, with: rule.replacement)
        }
        return output
    }

    /// Returns true if a paragraph is a pure visual divider or author-note filler that should be skipped during speech.
    public func shouldSkipParagraph(_ paragraph: String) -> Bool {
        lock.lock()
        let enabled = cachedSkipDividers
        lock.unlock()
        guard enabled else { return false }
        let trimmed = paragraph.replacingOccurrences(of: "　", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        // Pure symbols / decorative scene dividers like `***`, `———`, `======`, `······`
        let hasSpeakable = trimmed.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
        if !hasSpeakable { return true }
        if trimmed.range(of: "^(?:PS|ps|P\\.S\\.|作者的话|求月票|求推荐票|求订阅)[：: ]", options: .regularExpression) != nil && trimmed.count <= 60 {
            return true
        }
        return false
    }

    public func addPronunciationRule(source: String, replacement: String, bookScope: String? = nil) {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !r.isEmpty else { return }
        pronunciationRules.insert(TTSPronunciationRule(source: s, replacement: r, bookScope: bookScope), at: 0)
    }

    public func togglePronunciationRule(id: String) {
        guard let idx = pronunciationRules.firstIndex(where: { $0.id == id }) else { return }
        pronunciationRules[idx].isEnabled.toggle()
    }

    public func deletePronunciationRule(id: String) {
        pronunciationRules.removeAll { $0.id == id }
    }

    public func resetPronunciationRules() {
        pronunciationRules = Self.builtInPronunciationRules
    }

    public func addVoiceBinding(bookTitle: String, characterName: String, actor: NeuralVoiceActor) {
        let trimmedBook = bookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let char = characterName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !char.isEmpty else { return }
        voiceBindings.removeAll { $0.bookTitle == trimmedBook && $0.characterName == char }
        voiceBindings.insert(BookVoiceBinding(bookTitle: trimmedBook, characterName: char, actor: actor), at: 0)
    }

    public static let defaultRulesKey = "LegadoReader_TTSPronunciation_v5"
    public static let defaultBindingsKey = "LegadoReader_TTSBindings_v5"

    public static func readPersistedSnapshot(
        from defaults: UserDefaults,
        rulesKey: String = defaultRulesKey,
        bindingsKey: String = defaultBindingsKey
    ) -> (rules: [TTSPronunciationRule], bindings: [BookVoiceBinding]) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        let rules: [TTSPronunciationRule]
        if let data = defaults.data(forKey: rulesKey),
           let decoded = try? JSONDecoder().decode([TTSPronunciationRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        let bindings: [BookVoiceBinding]
        if let data = defaults.data(forKey: bindingsKey),
           let decoded = try? JSONDecoder().decode([BookVoiceBinding].self, from: data) {
            bindings = decoded
        } else {
            bindings = []
        }
        return (rules, bindings)
    }

    public static func mergePersistedBackup(
        rules incomingRules: [TTSPronunciationRule],
        bindings incomingBindings: [BookVoiceBinding],
        into defaults: UserDefaults,
        rulesKey: String = defaultRulesKey,
        bindingsKey: String = defaultBindingsKey
    ) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        if !incomingRules.isEmpty {
            let hasPersistedRules = defaults.data(forKey: rulesKey) != nil
            var mergedRules: [TTSPronunciationRule]
            if let data = defaults.data(forKey: rulesKey),
               let decoded = try? JSONDecoder().decode([TTSPronunciationRule].self, from: data) {
                mergedRules = decoded
            } else {
                mergedRules = hasPersistedRules ? [] : builtInPronunciationRules
            }
            var seen = Set(mergedRules.map { "\($0.source)#\($0.bookScope ?? "")" })
            var changed = false
            for rule in incomingRules {
                let key = "\(rule.source)#\(rule.bookScope ?? "")"
                if seen.insert(key).inserted {
                    mergedRules.append(rule)
                    changed = true
                }
            }
            if changed, let data = try? JSONEncoder().encode(mergedRules) {
                defaults.set(data, forKey: rulesKey)
            }
        }
        if !incomingBindings.isEmpty {
            var mergedBindings: [BookVoiceBinding]
            if let data = defaults.data(forKey: bindingsKey),
               let decoded = try? JSONDecoder().decode([BookVoiceBinding].self, from: data) {
                mergedBindings = decoded
            } else {
                mergedBindings = []
            }
            var seen = Set(mergedBindings.map { "\($0.bookTitle)#\($0.characterName)" })
            var changed = false
            for binding in incomingBindings {
                let key = "\(binding.bookTitle)#\(binding.characterName)"
                if seen.insert(key).inserted {
                    mergedBindings.append(binding)
                    changed = true
                }
            }
            if changed, let data = try? JSONEncoder().encode(mergedBindings) {
                defaults.set(data, forKey: bindingsKey)
            }
        }
    }

    public func reloadFromDefaults() {
        let hasRulesData = defaults.data(forKey: rulesKey) != nil
        let hasBindingsData = defaults.data(forKey: bindingsKey) != nil
        let snap = Self.readPersistedSnapshot(from: defaults, rulesKey: rulesKey, bindingsKey: bindingsKey)
        let apply = {
            if hasRulesData {
                self.pronunciationRules = snap.rules
            }
            if hasBindingsData {
                self.voiceBindings = snap.bindings
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    public func deleteVoiceBinding(id: String) {
        voiceBindings.removeAll { $0.id == id }
    }
}

// MARK: - Optional Custom HTTP / OpenAI-Compatible TTS Client
public final class CustomHTTPTTSClient {
    public static let shared = CustomHTTPTTSClient()
    private init() {}

    public func synthesize(
        text: String,
        rateMultiplier: Float,
        config: CustomHTTPTTSConfig,
        apiKey: String,
        network: NetworkManager = .shared
    ) async throws -> Data {
        try Task.checkCancellation()
        let safeRate = rateMultiplier.isFinite ? rateMultiplier : 1.0
        switch config.mode {
        case .disabled, .localOnly:
            throw URLError(.cancelled)
        case .openAICompatible:
            guard let url = URL(string: config.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let payload: [String: Any] = [
                "model": config.model,
                "input": text,
                "voice": config.voiceName,
                "response_format": "mp3",
                "speed": max(0.5, min(2.0, Double(safeRate)))
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (data, resp) = try await network.performDataRequest(
                req,
                maxBytes: 10 * 1024 * 1024,
                disallowHTTPSDowngrade: true
            )
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  Self.isLikelyAudioResponse(http: http, data: data) else {
                throw URLError(.badServerResponse)
            }
            return data

        case .legadoHttpTemplate:
            let template = config.urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !template.isEmpty else { throw URLError(.badURL) }
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let encodedText = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
            let speedStr = String(format: "%.2f", max(0.5, min(2.5, safeRate)))
            let rendered = template
                .replacingOccurrences(of: "{{speakText}}", with: encodedText)
                .replacingOccurrences(of: "{{speakSpeed}}", with: speedStr)
                .replacingOccurrences(of: "{{java.encodeURI(speakText)}}", with: encodedText)
            guard let url = URL(string: rendered), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                throw URLError(.badURL)
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let (data, resp) = try await network.performDataRequest(
                req,
                maxBytes: 10 * 1024 * 1024,
                disallowHTTPSDowngrade: true
            )
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  Self.isLikelyAudioResponse(http: http, data: data) else {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }

    private static func isLikelyAudioResponse(http: HTTPURLResponse, data: Data) -> Bool {
        guard data.count > 256 else { return false }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("application/json") || contentType.contains("text/html")
            || contentType.contains("text/plain") || contentType.contains("application/xml") {
            return false
        }
        return true
    }
}
