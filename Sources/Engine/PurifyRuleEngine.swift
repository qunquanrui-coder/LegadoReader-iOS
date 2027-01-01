import Foundation
import Combine
import CryptoKit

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
            let digest = SHA256.hash(data: Data("\(name)\u{1F}\(pattern)\u{1F}\(replacement)\u{1F}\(isRegex)".utf8))
            let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
            self.id = "auto.\(hex)"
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
    private enum CachedRegexEntry {
        case valid(NSRegularExpression)
        case invalid
    }

    private static let persistenceLock = NSLock()
    private let enabledKey: String
    private var cachedEnabled: Bool = true
    private var cachedRules: [PurifyRule] = []
    private var compiledRegexCache: [String: CachedRegexEntry] = [:]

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
            let snapshot = rules
            lock.unlock()
            Self.persistenceLock.lock()
            if let data = try? JSONEncoder().encode(snapshot) {
                defaults.set(data, forKey: rulesKey)
            }
            Self.persistenceLock.unlock()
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
        var strippedCorruptReplacements = false
        if let data = defaults.data(forKey: rulesKey),
           let decoded = try? JSONDecoder().decode([PurifyRule].self, from: data) {
            // Auto-heal only legacy broken @js:/<js> replacement strings that would paste code into prose;
            // preserve all regex patterns intact (unsafe regexes are skipped at runtime and flagged in UI).
            let validReplacements = decoded.filter { Self.isSafeReplacement($0.replacement) }
            strippedCorruptReplacements = validReplacements.count != decoded.count
            initialRules = validReplacements
        } else {
            initialRules = Self.builtInRules
        }
        self.cachedEnabled = enabled
        self.cachedRules = initialRules
        self.isGlobalPurifyEnabled = enabled
        self.rules = initialRules
        if strippedCorruptReplacements, let data = try? JSONEncoder().encode(initialRules) {
            defaults.set(data, forKey: rulesKey)
        }
    }

    /// Validates whether a regex pattern is safe to execute (length-bounded, no classic nested quantifier traps).
    public static func isSafePattern(_ pattern: String, isRegex: Bool) -> Bool {
        guard !pattern.isEmpty, pattern.utf8.count <= 2048 else { return false }
        guard isRegex else { return true }
        let dangerousTraps = ["(.+)+", "(.*)*", "(.*)+", "(.+)*", "([\\s\\S]+)+", "([\\s\\S]*)*"]
        if dangerousTraps.contains(where: { pattern.contains($0) }) { return false }
        if hasNestedRepeatingQuantifier(pattern) { return false }
        return (try? NSRegularExpression(pattern: pattern)) != nil
    }

    /// Detects classic catastrophic nested-quantifier groups whose entire body is a single repeated atom
    /// (e.g. `(a+)+`, `([a-z]+)*`, `(a{1,5})+`, `(?:a+)+`) while permitting practical real-world
    /// multi-token patterns with explicit delimiters such as `(?:\s*\n)+`, `(?:第\d+章\s)+`,
    /// `(?:<[^>]*>)+`, and `(?:\.\s*){3,}` (runtime timeout handles any remaining edge cases).
    private static func hasNestedRepeatingQuantifier(_ pattern: String) -> Bool {
        let chars = Array(pattern)
        var groupStartStack: [Int] = []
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
                groupStartStack.append(i)
                i += 1
                continue
            }
            if c == ")", let openIdx = groupStartStack.popLast() {
                let nextIdx = i + 1
                if isRepeatingQuantifier(in: chars, at: nextIdx) {
                    var bodyStart = openIdx + 1
                    // Skip non-capturing / inline-flag group prefix like `(?:` or `(?i:`
                    if bodyStart < i && chars[bodyStart] == "?" {
                        if let colonIdx = chars[bodyStart..<i].firstIndex(of: ":") {
                            bodyStart = colonIdx + 1
                        }
                    }
                    let body = Array(chars[bodyStart..<i])
                    if isSingleRepeatedAtomOrAlternation(body) {
                        return true
                    }
                }
                i += 1
                continue
            }
            i += 1
        }
        return false
    }

    private static func isRepeatingQuantifier(in chars: [Character], at index: Int) -> Bool {
        guard index < chars.count else { return false }
        let c = chars[index]
        if c == "+" || c == "*" { return true }
        if c == "{" {
            if let closeIdx = chars[index...].firstIndex(of: "}") {
                let body = String(chars[(index + 1)..<closeIdx])
                let parts = body.split(separator: ",", omittingEmptySubsequences: false)
                if parts.count == 2 {
                    let upper = parts[1].trimmingCharacters(in: .whitespaces)
                    return upper.isEmpty || (Int(upper) ?? 0) >= 2
                } else if parts.count == 1, let exact = Int(parts[0].trimmingCharacters(in: .whitespaces)) {
                    return exact >= 2
                }
            }
        }
        return false
    }

    /// Returns true when every top-level alternation branch inside a repeated group is itself a
    /// single repeated atom (e.g. `a+`, `[a-z]*`, `\w+`, `a{1,5}`), or when identical/prefix-overlapping
    /// branches repeat without separating literals.
    private static func isSingleRepeatedAtomOrAlternation(_ body: [Character]) -> Bool {
        guard !body.isEmpty else { return false }
        // Split top-level branches on `|` outside char classes / nested parens
        var branches: [[Character]] = []
        var current: [Character] = []
        var parenDepth = 0
        var inClass = false
        var idx = 0
        while idx < body.count {
            let c = body[idx]
            if c == "\\" {
                current.append(c)
                if idx + 1 < body.count { current.append(body[idx + 1]) }
                idx += 2
                continue
            }
            if c == "[" && !inClass { inClass = true }
            else if c == "]" && inClass { inClass = false }
            else if !inClass && c == "(" { parenDepth += 1 }
            else if !inClass && c == ")" { parenDepth = max(0, parenDepth - 1) }
            else if !inClass && parenDepth == 0 && c == "|" {
                branches.append(current)
                current = []
                idx += 1
                continue
            }
            current.append(c)
            idx += 1
        }
        branches.append(current)

        for branch in branches {
            if isEntirelySingleQuantifiedAtom(branch) {
                return true
            }
        }
        // Detect overlapping literal alternation inside a repeated group like `(a|a)+` or `(a|aa)+`
        if branches.count >= 2 {
            let cleanBranches = branches.map { String($0) }.filter { !$0.isEmpty }
            if Set(cleanBranches).count < cleanBranches.count {
                return true
            }
            for a in cleanBranches {
                for b in cleanBranches where a != b {
                    if a.count <= 4 && b.count <= 8 && (b == a + a || a == b + b) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static func isEntirelySingleQuantifiedAtom(_ branch: [Character]) -> Bool {
        // Strip redundant outer grouping parentheses so `((a+))+` is detected as a nested quantifier
        var slice = branch
        var unwrapGuard = 0
        while slice.count >= 2 && slice.first == "(" && slice.last == ")" && unwrapGuard < 8 {
            var depth = 0
            var inClass = false
            var wrapsWhole = true
            var idx = 0
            while idx < slice.count {
                if slice[idx] == "\\" { idx += 2; continue }
                if slice[idx] == "[" && !inClass { inClass = true }
                else if slice[idx] == "]" && inClass { inClass = false }
                else if !inClass && slice[idx] == "(" { depth += 1 }
                else if !inClass && slice[idx] == ")" {
                    depth -= 1
                    if depth == 0 && idx < slice.count - 1 {
                        wrapsWhole = false
                        break
                    }
                }
                idx += 1
            }
            guard wrapsWhole else { break }
            var innerStart = 1
            if innerStart < slice.count - 1 && slice[innerStart] == "?" {
                if let colonIdx = slice[innerStart..<(slice.count - 1)].firstIndex(of: ":") {
                    innerStart = colonIdx + 1
                }
            }
            slice = Array(slice[innerStart..<(slice.count - 1)])
            unwrapGuard += 1
        }
        guard slice.count >= 2 else { return false }
        var pos = 0
        // Consume exactly one atom
        if slice[pos] == "\\" {
            pos += 2
            if pos > slice.count { return false }
        } else if slice[pos] == "[" {
            pos += 1
            while pos < slice.count {
                if slice[pos] == "\\" { pos += 2; continue }
                if slice[pos] == "]" { pos += 1; break }
                pos += 1
            }
        } else if slice[pos] == "(" {
            var depth = 1
            pos += 1
            var inClass = false
            while pos < slice.count && depth > 0 {
                if slice[pos] == "\\" { pos += 2; continue }
                if slice[pos] == "[" && !inClass { inClass = true }
                else if slice[pos] == "]" && inClass { inClass = false }
                else if !inClass && slice[pos] == "(" { depth += 1 }
                else if !inClass && slice[pos] == ")" { depth -= 1 }
                pos += 1
            }
        } else {
            pos += 1
        }
        guard pos < slice.count, isRepeatingQuantifier(in: slice, at: pos) else {
            return false
        }
        // Advance past the quantifier (+, *, or {m,n}) and optional lazy/possessive modifier (?/+)
        if slice[pos] == "{" {
            guard let closeIdx = slice[pos...].firstIndex(of: "}") else { return false }
            pos = closeIdx + 1
        } else {
            pos += 1
        }
        if pos < slice.count && (slice[pos] == "?" || slice[pos] == "+") {
            pos += 1
        }
        return pos == slice.count
    }

    /// Fast-path character-set stripper for pure single-character-class deletion rules (e.g. zero-width
    /// characters `[\u200B\u200C\u200D\uFEFF\u00AD]` with empty replacement), avoiding the 4096 match cap.
    /// Reports `isInvisibleOnly` when every stripped scalar is an invisible Unicode format character (`Cf`)
    /// so stripping massive zero-width anti-scraping injections never trips the visible-prose circuit breaker.
    private static func fastStripSimpleCharClass(in text: String, pattern: String) -> (result: String, isInvisibleOnly: Bool)? {
        guard pattern.hasPrefix("["), pattern.hasSuffix("]"), pattern.count >= 3 else { return nil }
        let inner = Array(pattern.dropFirst().dropLast())
        guard !inner.isEmpty, inner[0] != "^" else { return nil }
        var scalars = Set<UnicodeScalar>()
        var i = 0
        while i < inner.count {
            let c = inner[i]
            if c == "-" || c == "[" || c == "]" { return nil }
            if c == "\\" {
                guard i + 1 < inner.count else { return nil }
                let esc = inner[i + 1]
                if esc == "u", i + 5 < inner.count {
                    let hex = String(inner[(i + 2)...(i + 5)])
                    guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else { return nil }
                    scalars.insert(scalar)
                    i += 6
                    continue
                }
                return nil
            }
            guard c.unicodeScalars.count == 1, let scalar = c.unicodeScalars.first else { return nil }
            scalars.insert(scalar)
            i += 1
        }
        guard !scalars.isEmpty else { return nil }
        let isInvisibleOnly = scalars.allSatisfy { $0.properties.generalCategory == .format }
        if !text.unicodeScalars.contains(where: { scalars.contains($0) }) {
            return (text, isInvisibleOnly)
        }
        let stripped = String(String.UnicodeScalarView(text.unicodeScalars.filter { !scalars.contains($0) }))
        return (stripped, isInvisibleOnly)
    }

    /// Runs a regex replacement with a strict per-rule time & progress budget via `.reportProgress` so pathological
    /// backtracking patterns (ReDoS) abort cleanly instead of freezing the reader.
    public static func boundedRegexReplace(
        in text: String,
        regex: NSRegularExpression,
        template: String,
        timeLimit: TimeInterval = 0.12,
        maxProgressTicks: Int = 8192,
        maxMatches: Int = 4096,
        maxOutputUTF16Length: Int = 2_000_000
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

        let safeLimit = max(fullRange.length + 4096, maxOutputUTF16Length)
        let refCount = template.filter { $0 == "$" }.count
        let templateUTF16 = template.utf16.count
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            if ProcessInfo.processInfo.systemUptime > deadline { return nil }
            if refCount > 0 {
                var longestCapture = 0
                for idx in 0..<match.numberOfRanges {
                    let r = match.range(at: idx)
                    if r.location != NSNotFound && r.length > longestCapture {
                        longestCapture = r.length
                    }
                }
                let (expanded, overflow) = refCount.multipliedReportingOverflow(by: longestCapture)
                if overflow || expanded > safeLimit || templateUTF16 > safeLimit - expanded {
                    return nil
                }
            }
            let replacement = regex.replacementString(for: match, in: text, offset: 0, template: template)
            let nextLength = mutable.length - match.range.length + (replacement as NSString).length
            if nextLength > safeLimit { return nil }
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

    /// Cached rule-safety check used by `purify(...)` and `PurifyRulesSheet` so UI rows and chapter
    /// loads do not recompile `NSRegularExpression` on every render/chapter.
    public func isSafeRuleCached(_ rule: PurifyRule) -> Bool {
        guard Self.isSafeReplacement(rule.replacement) else { return false }
        if rule.isRegex {
            return safeCompiledRegex(for: rule.pattern) != nil
        }
        return Self.isSafePattern(rule.pattern, isRegex: false)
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
            guard Self.isSafeReplacement(rule.replacement) else { continue }
            let candidate: String
            var skipLengthLossCircuitBreaker = false
            if rule.isRegex {
                guard let regex = safeCompiledRegex(for: rule.pattern) else { continue }
                if rule.replacement.isEmpty,
                   let fast = Self.fastStripSimpleCharClass(in: current, pattern: rule.pattern) {
                    candidate = fast.result
                    skipLengthLossCircuitBreaker = fast.isInvisibleOnly
                } else {
                    guard let replaced = Self.boundedRegexReplace(in: current, regex: regex, template: rule.replacement) else {
                        continue
                    }
                    candidate = replaced
                }
            } else {
                guard Self.isSafePattern(rule.pattern, isRegex: false) else { continue }
                if rule.replacement.utf16.count > rule.pattern.utf16.count {
                    let maxAllowed = max(current.utf16.count * 2, current.utf16.count + 4096)
                    let deltaPerHit = rule.replacement.utf16.count - rule.pattern.utf16.count
                    var count = 0
                    var searchStart = current.startIndex
                    var exceedsBudget = false
                    while let range = current.range(of: rule.pattern, range: searchStart..<current.endIndex) {
                        count += 1
                        if current.utf16.count + count * deltaPerHit > maxAllowed {
                            exceedsBudget = true
                            break
                        }
                        searchStart = range.upperBound
                    }
                    if exceedsBudget { continue }
                }
                candidate = current.replacingOccurrences(of: rule.pattern, with: rule.replacement)
            }
            // Circuit breaker 1: never wipe out >60% of a non-trivial chapter (skipped for invisible format-char stripping).
            if !skipLengthLossCircuitBreaker && current.count >= 80 && candidate.trimmingCharacters(in: .whitespacesAndNewlines).count < Int(Double(current.count) * 0.4) {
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
        var importedIDs: [String] = []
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
                importedIDs.append(next.id)
            } else {
                byPattern[item.pattern] = merged.count
                merged.append(item)
                added += 1
                importedIDs.append(item.id)
            }
        }
        if !importedIDs.isEmpty {
            let now = Date()
            SyncTombstoneStore.update(in: defaults) { tombstones in
                for id in importedIDs { tombstones.markRevivedPurifyRule(id, at: now) }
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
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markDeletedPurifyRule(id)
        }
    }

    public func addCustomRule(name: String, pattern: String, replacement: String, isRegex: Bool) -> Bool {
        guard Self.isSafePattern(pattern, isRegex: isRegex), Self.isSafeReplacement(replacement) else { return false }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let rule = PurifyRule(
            name: cleanName.isEmpty ? "自定义规则" : cleanName,
            group: "自定义",
            pattern: pattern,
            replacement: replacement,
            isRegex: isRegex,
            isEnabled: true
        )
        rules.insert(rule, at: 0)
        SyncTombstoneStore.update(in: defaults) { tombstones in
            tombstones.markRevivedPurifyRule(rule.id)
        }
        return true
    }

    public func resetToBuiltIn() {
        let removedCustomIDs = Set(rules.map(\.id)).subtracting(Set(Self.builtInRules.map(\.id)))
        rules = Self.builtInRules
        isGlobalPurifyEnabled = true
        let builtInIDs = Set(Self.builtInRules.map(\.id))
        let now = Date()
        SyncTombstoneStore.update(in: defaults) { tombstones in
            for id in removedCustomIDs { tombstones.markDeletedPurifyRule(id, at: now) }
            for id in builtInIDs { tombstones.markRevivedPurifyRule(id, at: now) }
        }
    }

    public static let defaultRulesKey = "LegadoReader_PurifyRules_v1"
    public static let defaultEnabledKey = "LegadoReader_PurifyEnabled_v1"

    public static func readPersistedSnapshot(
        from defaults: UserDefaults,
        rulesKey: String = defaultRulesKey
    ) -> [PurifyRule] {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        guard let data = defaults.data(forKey: rulesKey),
              let decoded = try? JSONDecoder().decode([PurifyRule].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func mergePersistedBackup(
        _ incoming: [PurifyRule],
        into defaults: UserDefaults,
        deletedRuleIDs: Set<String> = [],
        rulesKey: String = defaultRulesKey
    ) {
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        let hasPersistedSnapshot = defaults.data(forKey: rulesKey) != nil
        var existing: [PurifyRule]
        if let data = defaults.data(forKey: rulesKey),
           let decoded = try? JSONDecoder().decode([PurifyRule].self, from: data) {
            existing = decoded
        } else if !hasPersistedSnapshot {
            existing = builtInRules
        } else {
            existing = []
        }
        var changed = false
        if !deletedRuleIDs.isEmpty {
            let before = existing.count
            existing.removeAll { deletedRuleIDs.contains($0.id) }
            if existing.count != before { changed = true }
        }
        var seenIDs = Set(existing.map(\.id))
        var seenKeys = Set(existing.map { "\($0.pattern)#\($0.replacement)#\($0.isRegex)" })
        for rule in incoming where !deletedRuleIDs.contains(rule.id) {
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
        Self.persistenceLock.lock()
        let data = defaults.data(forKey: rulesKey)
        Self.persistenceLock.unlock()
        guard let data, let decoded = try? JSONDecoder().decode([PurifyRule].self, from: data) else { return }
        if Thread.isMainThread {
            rules = decoded
        } else {
            DispatchQueue.main.async { self.rules = decoded }
        }
    }

    private func safeCompiledRegex(for pattern: String) -> NSRegularExpression? {
        lock.lock()
        if let existing = compiledRegexCache[pattern] {
            lock.unlock()
            switch existing {
            case .valid(let regex): return regex
            case .invalid: return nil
            }
        }
        lock.unlock()

        let compiled: CachedRegexEntry
        if Self.isSafePattern(pattern, isRegex: true), let regex = try? NSRegularExpression(pattern: pattern) {
            compiled = .valid(regex)
        } else {
            compiled = .invalid
        }
        lock.lock()
        if compiledRegexCache.count >= 2048 { compiledRegexCache.removeAll(keepingCapacity: true) }
        compiledRegexCache[pattern] = compiled
        lock.unlock()
        switch compiled {
        case .valid(let regex): return regex
        case .invalid: return nil
        }
    }
}
