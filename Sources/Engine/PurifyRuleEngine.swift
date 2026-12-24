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

    /// Validates whether a regex pattern is safe to execute (length-bounded, no nested repeating quantifier traps).
    public static func isSafePattern(_ pattern: String, isRegex: Bool) -> Bool {
        guard !pattern.isEmpty, pattern.utf8.count <= 2048 else { return false }
        guard isRegex else { return true }
        let dangerousTraps = ["(.+)+", "(.*)*", "(.*)+", "(.+)*", "([\\s\\S]+)+", "([\\s\\S]*)*"]
        if dangerousTraps.contains(where: { pattern.contains($0) }) { return false }
        if hasNestedRepeatingQuantifier(pattern) { return false }
        return (try? NSRegularExpression(pattern: pattern)) != nil
    }

    /// Detects repeating groups that themselves contain an unbounded/repeating quantifier (e.g. `(a+)+`, `([a-z]*)*`, `(a{1,5})+`).
    private static func hasNestedRepeatingQuantifier(_ pattern: String) -> Bool {
        let chars = Array(pattern)
        var groupHasRepeater: [Bool] = []
        var inCharClass = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\" {
                i += 2
                continue
            }
            if c == "[" && !inCharClass {
                inCharClass = true
                i += 1
                continue
            }
            if c == "]" && inCharClass {
                inCharClass = false
                i += 1
                continue
            }
            if inCharClass {
                i += 1
                continue
            }
            if c == "(" {
                groupHasRepeater.append(false)
                i += 1
                continue
            }
            if c == ")" {
                let innerHadRepeater = groupHasRepeater.popLast() ?? false
                // Inspect whether this closing group is immediately followed by a repeating quantifier (+, *, or {m,n} with upper >= 2/unbounded)
                let nextIdx = i + 1
                var outerIsRepeater = false
                if nextIdx < chars.count {
                    let next = chars[nextIdx]
                    if next == "+" || next == "*" {
                        outerIsRepeater = true
                    } else if next == "{" {
                        if let closeIdx = chars[nextIdx...].firstIndex(of: "}") {
                            let body = String(chars[(nextIdx + 1)..<closeIdx])
                            let parts = body.split(separator: ",", omittingEmptySubsequences: false)
                            if parts.count == 2 {
                                let upper = parts[1].trimmingCharacters(in: .whitespaces)
                                if upper.isEmpty || (Int(upper) ?? 0) >= 2 {
                                    outerIsRepeater = true
                                }
                            } else if parts.count == 1, let exact = Int(parts[0].trimmingCharacters(in: .whitespaces)), exact >= 2 {
                                outerIsRepeater = true
                            }
                        }
                    }
                }
                if innerHadRepeater && outerIsRepeater {
                    return true
                }
                if (innerHadRepeater || outerIsRepeater), !groupHasRepeater.isEmpty {
                    groupHasRepeater[groupHasRepeater.count - 1] = true
                }
                i += 1
                continue
            }
            if (c == "+" || c == "*") && !groupHasRepeater.isEmpty {
                groupHasRepeater[groupHasRepeater.count - 1] = true
            } else if c == "{" && !groupHasRepeater.isEmpty {
                if let closeIdx = chars[i...].firstIndex(of: "}") {
                    let body = String(chars[(i + 1)..<closeIdx])
                    let parts = body.split(separator: ",", omittingEmptySubsequences: false)
                    let isRepeater: Bool
                    if parts.count == 2 {
                        let upper = parts[1].trimmingCharacters(in: .whitespaces)
                        isRepeater = upper.isEmpty || (Int(upper) ?? 0) >= 2
                    } else if parts.count == 1, let exact = Int(parts[0].trimmingCharacters(in: .whitespaces)) {
                        isRepeater = exact >= 2
                    } else {
                        isRepeater = false
                    }
                    if isRepeater {
                        groupHasRepeater[groupHasRepeater.count - 1] = true
                    }
                    i = closeIdx + 1
                    continue
                }
            }
            i += 1
        }
        return false
    }

    /// Runs a regex replacement with a strict per-rule time & progress budget via `.reportProgress` so pathological
    /// backtracking patterns (ReDoS) abort cleanly instead of freezing the reader.
    public static func boundedRegexReplace(
        in text: String,
        regex: NSRegularExpression,
        template: String,
        timeLimit: TimeInterval = 0.12,
        maxProgressTicks: Int = 8192,
        maxMatches: Int = 4096
    ) -> String? {
        let deadline = ProcessInfo.processInfo.systemUptime + max(0.01, min(1.0, timeLimit))
        var ticks = 0
        var timedOut = false
        var matches: [NSTextCheckingResult] = []
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        regex.enumerateMatches(in: text, options: [.reportProgress], range: fullRange) { result, _, stop in
            ticks += 1
            if ticks > maxProgressTicks || ProcessInfo.processInfo.systemUptime > deadline {
                timedOut = true
                stop.pointee = true
                return
            }
            if let result {
                if matches.count >= maxMatches {
                    timedOut = true
                    stop.pointee = true
                    return
                }
                matches.append(result)
            }
        }
        if timedOut { return nil }
        guard !matches.isEmpty else { return text }

        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            if ProcessInfo.processInfo.systemUptime > deadline { return nil }
            let replacement = regex.replacementString(for: match, in: text, offset: 0, template: template)
            mutable.replaceCharacters(in: match.range, with: replacement)
        }
        return mutable as String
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
                guard let regex = compiledRegex(for: rule.pattern),
                      let replaced = Self.boundedRegexReplace(in: current, regex: regex, template: rule.replacement) else {
                    continue
                }
                candidate = replaced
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

    public static let defaultRulesKey = "LegadoReader_PurifyRules_v1"
    public static let defaultEnabledKey = "LegadoReader_PurifyEnabled_v1"

    public static func readPersistedSnapshot(
        from defaults: UserDefaults,
        rulesKey: String = defaultRulesKey
    ) -> [PurifyRule] {
        guard let data = defaults.data(forKey: rulesKey),
              let decoded = try? JSONDecoder().decode([PurifyRule].self, from: data) else {
            return []
        }
        return decoded.filter { isSafeRule($0) }
    }

    public static func mergePersistedBackup(
        _ incoming: [PurifyRule],
        into defaults: UserDefaults,
        rulesKey: String = defaultRulesKey
    ) {
        var existing = readPersistedSnapshot(from: defaults, rulesKey: rulesKey)
        if existing.isEmpty {
            existing = builtInRules
        }
        var seenIDs = Set(existing.map(\.id))
        var seenKeys = Set(existing.map { "\($0.pattern)#\($0.replacement)#\($0.isRegex)" })
        var changed = false
        for rule in incoming where isSafeRule(rule) {
            let key = "\(rule.pattern)#\(rule.replacement)#\(rule.isRegex)"
            if seenIDs.contains(rule.id) || seenKeys.contains(key) { continue }
            seenIDs.insert(rule.id)
            seenKeys.insert(key)
            existing.append(rule)
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(existing) {
            defaults.set(data, forKey: rulesKey)
        }
    }

    public func reloadFromDefaults() {
        let loaded = Self.readPersistedSnapshot(from: defaults, rulesKey: rulesKey)
        if !loaded.isEmpty {
            rules = loaded
        }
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
