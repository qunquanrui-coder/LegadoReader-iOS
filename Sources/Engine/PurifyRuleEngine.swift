import Foundation
import Combine

/// Compatible with Legado ReplaceRule JSON format (including community purify rule packs like 乌云净化).
public struct PurifyRule: Identifiable, Codable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var group: String
    public var pattern: String
    public var replacement: String
    public var isRegex: Bool
    public var isEnabled: Bool
    public var scope: String?

    enum CodingKeys: String, CodingKey {
        case id, name, group, pattern, replacement, isRegex, isEnabled, scope
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        group: String = "内置净化",
        pattern: String,
        replacement: String = "",
        isRegex: Bool = true,
        isEnabled: Bool = true,
        scope: String? = nil
    ) {
        self.id = id
        self.name = name
        self.group = group
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.isEnabled = isEnabled
        self.scope = scope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = (try? c.decode(String.self, forKey: .name))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pattern = (try? c.decode(String.self, forKey: .pattern)) ?? ""
        let replacement = (try? c.decode(String.self, forKey: .replacement)) ?? ""
        let group = (try? c.decode(String.self, forKey: .group))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "导入净化"
        let isRegex = (try? c.decode(Bool.self, forKey: .isRegex)) ?? true
        let isEnabled = (try? c.decode(Bool.self, forKey: .isEnabled)) ?? true
        let scope = try? c.decodeIfPresent(String.self, forKey: .scope)
        if let rawId = try? c.decode(String.self, forKey: .id), !rawId.isEmpty {
            self.id = rawId
        } else if let intId = try? c.decode(Int64.self, forKey: .id) {
            self.id = String(intId)
        } else {
            self.id = "\(name)#\(pattern.hashValue)"
        }
        self.name = name.isEmpty ? "未命名规则" : name
        self.group = group.isEmpty ? "导入净化" : group
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.isEnabled = isEnabled
        self.scope = scope
    }
}

/// Thread-safe global novel content purification engine with anti-ReDoS and anti-false-positive safeguards.
public final class PurifyRuleEngine: ObservableObject, @unchecked Sendable {
    public static let shared = PurifyRuleEngine()

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let rulesKey: String
    private let enabledKey: String
    private var cachedEnabled: Bool = true
    private var cachedRules: [PurifyRule] = []
    private var compiledRegexCache: [String: NSRegularExpression] = [:]

    @Published public var isGlobalPurifyEnabled: Bool {
        didSet {
            lock.lock()
            cachedEnabled = isGlobalPurifyEnabled
            defaults.set(isGlobalPurifyEnabled, forKey: enabledKey)
            lock.unlock()
        }
    }

    @Published public var rules: [PurifyRule] {
        didSet {
            lock.lock()
            cachedRules = rules
            if let data = try? JSONEncoder().encode(rules) {
                defaults.set(data, forKey: rulesKey)
            }
            lock.unlock()
        }
    }

    public static let builtInRules: [PurifyRule] = [
        PurifyRule(
            id: "builtin.site.domain.promo",
            name: "网站域名推广行",
            group: "内置净化",
            pattern: "(?m)^[\\s　]*(?:请记住本站域名|一秒记住|天才一秒记住|最新章节请访问|手机版阅读网址|本书首发|最快更新|无弹窗小说网|笔趣阁手机端|免费阅读|无广告全文字).*$",
            replacement: "",
            isRegex: true,
            isEnabled: true
        ),
        PurifyRule(
            id: "builtin.bracket.site.watermark",
            name: "括号内网址水印",
            group: "内置净化",
            pattern: "[（(\\[【][^\\n（）()\\[\\]【】]{0,28}(?:www\\.|\\.com|\\.net|\\.org|\\.cc|\\.la|\\.co|\\.info|\\.xyz|\\.vip|\\.top|笔趣阁|小说网|书阁|文学网)[^\\n（）()\\[\\]【】]{0,20}[）)\\]】]",
            replacement: "",
            isRegex: true,
            isEnabled: true
        ),
        PurifyRule(
            id: "builtin.paging.prompt",
            name: "翻页防盗提示行",
            group: "内置净化",
            pattern: "(?m)^[\\s　]*(?:本章未完[，,。]?\\s*(?:请|請)?(?:点击|點擊)?下一[页頁](?:继续阅读|繼續閱讀)|小主，这个章节后面还有哦.*|这章没有结束，请点击下一页继续阅读.*|请点击下一页继续阅读.*|喜欢.*请大家收藏.*|温馨提示[：:].*(?:浏览器|转码|防盗).*|为防止内容获取不全.*|请勿使用浏览器阅读模式.*)[。.!！]?$",
            replacement: "",
            isRegex: true,
            isEnabled: true
        ),
        PurifyRule(
            id: "builtin.vote.begging",
            name: "段末求票/收藏括号",
            group: "内置净化",
            pattern: "(?m)^[\\s　]*[（(\\[【](?:求月票|求推荐票|求订阅|求收藏|求打赏|求追读|感谢.*打赏|PS[：:].{0,40}(?:月票|推荐|订阅|更新))[）)\\]】][。.!！]?$",
            replacement: "",
            isRegex: true,
            isEnabled: true
        ),
        PurifyRule(
            id: "builtin.zero.width",
            name: "隐藏零宽防盗字符",
            group: "内置净化",
            pattern: "[\\u200B\\u200C\\u200D\\uFEFF\\u00AD]",
            replacement: "",
            isRegex: true,
            isEnabled: true
        ),
        PurifyRule(
            id: "builtin.standalone.url",
            name: "独立网址广告行",
            group: "内置净化",
            pattern: "(?mi)^[\\s　]*(?:https?://)?(?:www\\.|m\\.)?[a-z0-9-]+\\.(?:com|net|org|cc|la|xyz|info|vip|top)(?:/[^\\s]*)?[\\s　]*$",
            replacement: "",
            isRegex: true,
            isEnabled: true
        )
    ]

    public init(
        defaults: UserDefaults = .standard,
        rulesKey: String = "LegadoReader_PurifyRules_v1",
        enabledKey: String = "LegadoReader_PurifyEnabled_v1"
    ) {
        self.defaults = defaults
        self.rulesKey = rulesKey
        self.enabledKey = enabledKey

        let enabled = defaults.object(forKey: enabledKey) as? Bool ?? true
        let initialRules: [PurifyRule]
        var sanitizedExisting = false
        if let data = defaults.data(forKey: rulesKey),
           let decoded = try? JSONDecoder().decode([PurifyRule].self, from: data) {
            let safeRules = decoded.filter { Self.isSafeRule($0) }
            sanitizedExisting = safeRules.count != decoded.count
            initialRules = safeRules
        } else {
            initialRules = Self.builtInRules
        }
        self.cachedEnabled = enabled
        self.cachedRules = initialRules
        self.isGlobalPurifyEnabled = enabled
        self.rules = initialRules
        if sanitizedExisting, let data = try? JSONEncoder().encode(initialRules) {
            defaults.set(data, forKey: rulesKey)
        }
    }

    /// Validates whether a regex pattern is safe to execute (length-bounded, no obvious nested quantifier traps).
    public static func isSafePattern(_ pattern: String, isRegex: Bool) -> Bool {
        guard !pattern.isEmpty, pattern.utf8.count <= 2048 else { return false }
        guard isRegex else { return true }
        let dangerousTraps = ["(.+)+", "(.*)*", "(.*)+", "(.+)*", "([\\s\\S]+)+", "([\\s\\S]*)*"]
        if dangerousTraps.contains(where: { pattern.contains($0) }) { return false }
        return (try? NSRegularExpression(pattern: pattern)) != nil
    }

    /// Rejects Legado JavaScript replacement templates (e.g. `@js:R=result;...` or `<js>...</js>`) that
    /// would otherwise be pasted verbatim into chapter prose by `NSRegularExpression`.
    public static func isSafeReplacement(_ replacement: String) -> Bool {
        guard replacement.utf8.count <= 2048 else { return false }
        let lower = replacement.lowercased()
        if lower.contains("@js:") || lower.contains("<js") || lower.contains("</js") || lower.contains("java.") {
            return false
        }
        return true
    }

    public static func isSafeRule(_ rule: PurifyRule) -> Bool {
        isSafePattern(rule.pattern, isRegex: rule.isRegex) && isSafeReplacement(rule.replacement)
    }

    /// Applies active purify rules to chapter prose while enforcing a false-positive circuit breaker.
    public func purify(_ text: String, bookTitle: String? = nil, sourceURL: String? = nil) -> String {
        guard !text.isEmpty else { return text }
        lock.lock()
        let enabled = cachedEnabled
        let activeRules = cachedRules.filter { $0.isEnabled }
        lock.unlock()
        guard enabled, !activeRules.isEmpty else { return text }

        var current = text
        for rule in activeRules {
            if let scope = rule.scope?.trimmingCharacters(in: .whitespacesAndNewlines), !scope.isEmpty {
                let targets = scope.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !targets.isEmpty {
                    let matchedTitle = bookTitle.map { title in targets.contains { title.localizedCaseInsensitiveContains($0) } } ?? false
                    let matchedSource = sourceURL.map { src in targets.contains { src.localizedCaseInsensitiveContains($0) } } ?? false
                    if !matchedTitle && !matchedSource { continue }
                }
            }
            guard Self.isSafeRule(rule) else { continue }
            let candidate: String
            if rule.isRegex {
                guard let regex = compiledRegex(for: rule.pattern) else { continue }
                let nsRange = NSRange(current.startIndex..., in: current)
                candidate = regex.stringByReplacingMatches(in: current, options: [], range: nsRange, withTemplate: rule.replacement)
            } else {
                candidate = current.replacingOccurrences(of: rule.pattern, with: rule.replacement)
            }
            // Circuit breaker 1: never wipe out >60% of a non-trivial chapter.
            if current.count >= 80 && candidate.trimmingCharacters(in: .whitespacesAndNewlines).count < Int(Double(current.count) * 0.4) {
                continue
            }
            // Circuit breaker 2: never allow a single purify rule to abnormally explode chapter length.
            if current.count >= 40 && candidate.count > max(current.count + 240, Int(Double(current.count) * 1.6)) {
                continue
            }
            current = candidate
        }
        return current
    }

    @discardableResult
    public func importRulesFromJSON(_ jsonString: String) throws -> (added: Int, updated: Int, skipped: Int) {
        guard let data = jsonString.data(using: .utf8) else {
            throw NSError(domain: "LegadoReader", code: -30, userInfo: [NSLocalizedDescriptionKey: "无效的净化规则编码"])
        }
        let decoder = JSONDecoder()
        let incoming: [PurifyRule]
        if let single = try? decoder.decode(PurifyRule.self, from: data) {
            incoming = [single]
        } else if let list = try? decoder.decode(LossyCodableList<PurifyRule>.self, from: data), !list.elements.isEmpty {
            incoming = list.elements
        } else {
            throw NSError(domain: "LegadoReader", code: -31, userInfo: [NSLocalizedDescriptionKey: "净化规则 JSON 格式不符合 Legado 规范"])
        }

        var merged = rules
        var byPattern = Dictionary(merged.enumerated().map { ($0.element.pattern, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var added = 0, updated = 0, skipped = 0
        for item in incoming {
            guard Self.isSafeRule(item) else {
                skipped += 1
                continue
            }
            if let existingIdx = byPattern[item.pattern] {
                var next = item
                next.isEnabled = merged[existingIdx].isEnabled
                merged[existingIdx] = next
                updated += 1
            } else {
                byPattern[item.pattern] = merged.count
                merged.append(item)
                added += 1
            }
        }
        rules = merged
        return (added, updated, skipped)
    }

    public func toggleRule(id: String) {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].isEnabled.toggle()
    }

    public func deleteRule(id: String) {
        rules.removeAll { $0.id == id }
    }

    public func addCustomRule(name: String, pattern: String, replacement: String, isRegex: Bool) -> Bool {
        guard Self.isSafePattern(pattern, isRegex: isRegex), Self.isSafeReplacement(replacement) else { return false }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        rules.insert(
            PurifyRule(
                name: cleanName.isEmpty ? "自定义规则" : cleanName,
                group: "自定义",
                pattern: pattern,
                replacement: replacement,
                isRegex: isRegex,
                isEnabled: true
            ),
            at: 0
        )
        return true
    }

    public func resetToBuiltIn() {
        rules = Self.builtInRules
        isGlobalPurifyEnabled = true
    }

    private func compiledRegex(for pattern: String) -> NSRegularExpression? {
        lock.lock()
        if let existing = compiledRegexCache[pattern] {
            lock.unlock()
            return existing
        }
        lock.unlock()
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        lock.lock()
        if compiledRegexCache.count > 256 { compiledRegexCache.removeAll() }
        compiledRegexCache[pattern] = regex
        lock.unlock()
        return regex
    }
}
