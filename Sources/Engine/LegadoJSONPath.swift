import Foundation
import CoreFoundation

/// Pure-Swift, bounded-recursion Legado JSONPath evaluator (`$.data.list[*]`, `@json:`, `{{$.id}}`, `$..key`).
/// Supports standard Legado search/bookInfo/TOC/content JSON API rules without executing arbitrary JavaScript.
public enum LegadoJSONPath {
    private static let maxDepth = 32
    private static let maxCollectedNodes = 50_000

    /// Returns true if a Legado rule or alternative targets JSON data.
    public static func isJSONRule(_ rawRule: String) -> Bool {
        let trimmed = stripPrefixModifiers(rawRule)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("@json:") || lower.hasPrefix("$.") || lower.hasPrefix("$[") || lower.hasPrefix("$..") || trimmed == "$" {
            return true
        }
        return trimmed.contains("{{$.") || trimmed.contains("{{$[") || trimmed.contains("{{$..")
    }

    /// Validates whether a single `||`-separated `bookList` / `chapterList` alternative is a supported JSONPath list selector.
    public static func isSupportedListRule(_ rawCandidate: String) -> Bool {
        var candidate = rawCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.hasPrefix("-") || candidate.hasPrefix("+") {
            candidate = String(candidate.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let lower = candidate.lowercased()
        if lower.hasPrefix("@json:") {
            candidate = String(candidate.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let normLower = candidate.lowercased()
        guard !candidate.isEmpty,
              !normLower.contains("@js:"), !normLower.contains("<js"), !normLower.contains("</js"),
              !candidate.contains(";"), !candidate.contains("{"), !candidate.contains("}"),
              !normLower.contains("java.") else {
            return false
        }
        // Reject filter predicates like [?(@.a==1)] unless we explicitly evaluate them
        if candidate.contains("[?(") { return false }
        let subParts = candidate.components(separatedBy: "&&")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !subParts.isEmpty else { return false }
        return subParts.allSatisfy { part in
            var p = part
            if p.lowercased().hasPrefix("@json:") {
                p = String(p.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return p.hasPrefix("$.") || p.hasPrefix("$[") || p.hasPrefix("$..") || p == "$"
        }
    }

    /// Parses raw JSON text (stripping UTF-8 BOM and surrounding whitespace) into Foundation JSON objects.
    public static func parseJSON(from text: String) -> Any? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\u{FEFF}") {
            trimmed.removeFirst()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let first = trimmed.first, first == "{" || first == "[" else { return nil }
        guard let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Evaluates a Legado list rule (`||` fallback, `&&` union, leading `-` reverse) and returns item nodes.
    public static func selectListItems(from root: Any, listRule: String) -> [Any] {
        let orAlternatives = listRule.components(separatedBy: "||")
        for rawAlt in orAlternatives {
            var alt = rawAlt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !alt.isEmpty else { continue }
            var reverseList = false
            if alt.hasPrefix("-") {
                reverseList = true
                alt = String(alt.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if alt.hasPrefix("+") {
                alt = String(alt.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard isSupportedListRule(alt) else { continue }

            let andParts = alt.components(separatedBy: "&&")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            var collected: [Any] = []
            for part in andParts {
                let nodes = selectNodes(from: root, path: part)
                for node in nodes {
                    if let arr = node as? [Any] {
                        collected.append(contentsOf: arr)
                    } else {
                        collected.append(node)
                    }
                    if collected.count >= maxCollectedNodes { break }
                }
                if collected.count >= maxCollectedNodes { break }
            }
            if !collected.isEmpty {
                if reverseList { collected.reverse() }
                return collected
            }
        }
        return []
    }

    /// Evaluates a single JSONPath expression (e.g. `$.data.list[*]`, `$..book_id`, `$[0:10]`) against `root`.
    public static func selectNodes(from root: Any, path rawPath: String) -> [Any] {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.lowercased().hasPrefix("@json:") {
            path = String(path.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !path.isEmpty else { return [] }
        if path == "$" { return [root] }
        if path.hasPrefix("$") {
            path = String(path.dropFirst())
        }
        let tokens = tokenizePath(path)
        var current: [Any] = [root]
        for token in tokens {
            guard !current.isEmpty else { break }
            var next: [Any] = []
            switch token {
            case .child(let key):
                for node in current {
                    if let dict = node as? [String: Any], let value = dict[key], !(value is NSNull) {
                        next.append(value)
                    } else if let arr = node as? [Any] {
                        // Legado shorthand: `$.items.name` traverses into elements of array
                        for element in arr {
                            if let dict = element as? [String: Any], let value = dict[key], !(value is NSNull) {
                                next.append(value)
                                if next.count >= maxCollectedNodes { break }
                            }
                        }
                    }
                    if next.count >= maxCollectedNodes { break }
                }
            case .recursive(let key):
                for node in current {
                    collectRecursive(node: node, key: key, depth: 0, into: &next)
                    if next.count >= maxCollectedNodes { break }
                }
            case .wildcard:
                for node in current {
                    if let arr = node as? [Any] {
                        for element in arr where !(element is NSNull) {
                            next.append(element)
                            if next.count >= maxCollectedNodes { break }
                        }
                    } else if let dict = node as? [String: Any] {
                        for key in dict.keys.sorted() {
                            guard let value = dict[key], !(value is NSNull) else { continue }
                            next.append(value)
                            if next.count >= maxCollectedNodes { break }
                        }
                    }
                    if next.count >= maxCollectedNodes { break }
                }
            case .index(let idx):
                for node in current {
                    guard let arr = node as? [Any], !arr.isEmpty else { continue }
                    let resolved = idx >= 0 ? idx : (arr.count + idx)
                    if resolved >= 0 && resolved < arr.count && !(arr[resolved] is NSNull) {
                        next.append(arr[resolved])
                    }
                }
            case .slice(let start, let end):
                for node in current {
                    guard next.count < maxCollectedNodes else { break }
                    guard let arr = node as? [Any], !arr.isEmpty else { continue }
                    let remaining = maxCollectedNodes - next.count
                    if start == -1 && end == 0 {
                        next.append(contentsOf: arr.reversed().lazy.filter { !($0 is NSNull) }.prefix(remaining))
                        continue
                    }
                    let lo = max(0, min(arr.count, (start ?? 0) >= 0 ? (start ?? 0) : arr.count + (start ?? 0)))
                    let hi = max(0, min(arr.count, (end ?? arr.count) >= 0 ? (end ?? arr.count) : arr.count + (end ?? arr.count)))
                    if lo < hi {
                        next.append(contentsOf: arr[lo..<hi].lazy.filter { !($0 is NSNull) }.prefix(remaining))
                    }
                }
            }
            current = next
        }
        return current
    }

    /// Extracts a string value from a JSON node using a full Legado rule (supporting `||`, `&&`, `{{$.field}}`, `##regex##rep`, `@js:` / `<js>`).
    public static func extractString(from node: Any, rule: String?, baseUrl: URL, isURLField: Bool = false) -> String? {
        guard let rule = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !rule.isEmpty else { return nil }
        let orAlternatives = splitRuleCombinator(rule, separator: "||")
        for alt in orAlternatives {
            let andParts = splitRuleCombinator(alt, separator: "&&")
            var combined: [String] = []
            for part in andParts {
                if let val = extractSingleString(from: node, rawRule: part, baseUrl: baseUrl, isURLField: isURLField), !val.isEmpty {
                    combined.append(val)
                }
            }
            if !combined.isEmpty {
                return combined.joined(separator: isURLField ? "" : " · ")
            }
        }
        return nil
    }

    // MARK: - Single Rule Evaluation
    private static func extractSingleString(from node: Any, rawRule: String, baseUrl: URL, isURLField: Bool) -> String? {
        let (cleanRaw, jsScripts) = LegadoJSEngine.shared.splitSelectorAndJS(rawRule)

        // Pure JS script on JSON node
        if cleanRaw.isEmpty && !jsScripts.isEmpty {
            var currentVal: String? = stringify(node)
            for script in jsScripts {
                guard let evaluated = LegadoJSEngine.shared.evaluate(script: script, result: currentVal, baseUrl: baseUrl.absoluteString) else {
                    return nil
                }
                currentVal = evaluated
            }
            return finalizeOutput(currentVal, baseUrl: baseUrl, isURLField: isURLField)
        }

        // Split trailing ##regex##replacement (ignoring ## inside {{...}} blocks)
        let (exprPart, regexPattern, regexReplacement, onlyFirstRegex) = splitTrailingRegex(cleanRaw)

        var result: String?
        if exprPart.contains("{{") && exprPart.contains("}}") {
            result = renderJSONTemplate(exprPart, node: node)
        } else {
            let path = stripPrefixModifiers(exprPart)
            if path.hasPrefix("$") {
                let values = selectNodes(from: node, path: path).compactMap(stringify).filter { !$0.isEmpty }
                if !values.isEmpty {
                    result = values.joined(separator: isURLField ? "" : "\n")
                }
            } else if let dict = node as? [String: Any], let direct = dict[path] {
                // Plain key fallback when a JSON source writes `author` instead of `$.author`
                result = stringify(direct)
            } else if exprPart.lowercased().hasPrefix("http://") || exprPart.lowercased().hasPrefix("https://") || exprPart.hasPrefix("/") {
                result = exprPart
            }
        }

        guard var value = result else { return nil }

        if let pattern = regexPattern {
            if let replaced = LegadoJSEngine.shared.replacePattern(pattern, in: value, with: regexReplacement, onlyFirst: onlyFirstRegex) {
                value = replaced
            } else if onlyFirstRegex || LegadoJSEngine.currentSession?.isCancelled == true || Task.isCancelled {
                return nil
            }
        }

        for script in jsScripts {
            guard let jsOut = LegadoJSEngine.shared.evaluate(script: script, result: value, baseUrl: baseUrl.absoluteString) else {
                return nil
            }
            value = jsOut
        }

        return finalizeOutput(value, baseUrl: baseUrl, isURLField: isURLField)
    }

    private static func renderJSONTemplate(_ template: String, node: Any) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\{\\{([^{}]+)\\}\\}") else { return nil }
        let matches = regex.matches(in: template, range: NSRange(template.startIndex..., in: template))
        guard !matches.isEmpty else { return template }

        var rendered = template
        var resolvedAnyPlaceholder = false
        for match in matches.reversed() {
            guard let fullRange = Range(match.range(at: 0), in: rendered),
                  let innerRange = Range(match.range(at: 1), in: rendered) else { continue }
            let inner = String(rendered[innerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let (exprPart, regexPattern, regexReplacement, onlyFirstRegex) = splitTrailingRegex(inner)
            let path = stripPrefixModifiers(exprPart)
            var extracted = ""
            if path.hasPrefix("$") {
                let values = selectNodes(from: node, path: path).compactMap(stringify).filter { !$0.isEmpty }
                extracted = values.joined(separator: " ")
            } else if let dict = node as? [String: Any], let direct = dict[path], let str = stringify(direct) {
                extracted = str
            }
            if !extracted.isEmpty {
                resolvedAnyPlaceholder = true
                if let pattern = regexPattern,
                   let replaced = LegadoJSEngine.shared.replacePattern(pattern, in: extracted, with: regexReplacement, onlyFirst: onlyFirstRegex) {
                    extracted = replaced
                }
            }
            rendered.replaceSubrange(fullRange, with: extracted)
        }
        return resolvedAnyPlaceholder ? rendered : nil
    }

    private static func finalizeOutput(_ raw: String?, baseUrl: URL, isURLField: Bool) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if isURLField, let commaOpt = value.range(of: ",{") {
            value = String(value[..<commaOpt.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty else { return nil }
        if isURLField || value.hasPrefix("/") {
            if !value.lowercased().hasPrefix("http://") && !value.lowercased().hasPrefix("https://") {
                if let resolved = URL(string: value, relativeTo: baseUrl)?.absoluteString {
                    return resolved
                }
            }
        }
        return value
    }

    // MARK: - Path Tokenizer & Helpers
    private enum PathToken {
        case child(String)
        case recursive(String)
        case wildcard
        case index(Int)
        case slice(Int?, Int?)
    }

    private static func tokenizePath(_ path: String) -> [PathToken] {
        var tokens: [PathToken] = []
        let chars = Array(path)
        var i = 0
        while i < chars.count {
            if chars[i] == "." {
                if i + 1 < chars.count && chars[i + 1] == "." {
                    i += 2
                    let key = readIdentifier(chars, &i)
                    if !key.isEmpty { tokens.append(.recursive(key)) }
                } else {
                    i += 1
                    if i < chars.count && chars[i] == "*" {
                        i += 1
                        tokens.append(.wildcard)
                    } else if i < chars.count && chars[i] == "[" {
                        // `$.[*]` shorthand: let the next iteration parse `[...]`
                        continue
                    } else {
                        let key = readIdentifier(chars, &i)
                        if !key.isEmpty { tokens.append(.child(key)) }
                    }
                }
            } else if chars[i] == "[" {
                i += 1
                var content = ""
                var quote: Character? = nil
                while i < chars.count {
                    let ch = chars[i]
                    if let q = quote {
                        if ch == q { quote = nil } else { content.append(ch) }
                    } else if ch == "'" || ch == "\"" {
                        quote = ch
                    } else if ch == "]" {
                        i += 1
                        break
                    } else {
                        content.append(ch)
                    }
                    i += 1
                }
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed == "*" {
                    tokens.append(.wildcard)
                } else if trimmed.contains(":") {
                    let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
                    let start = parts.first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    let end = parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) : nil
                    tokens.append(.slice(start, end))
                } else if let idx = Int(trimmed) {
                    tokens.append(.index(idx))
                } else if !trimmed.isEmpty {
                    tokens.append(.child(trimmed))
                }
            } else {
                let key = readIdentifier(chars, &i)
                if !key.isEmpty { tokens.append(.child(key)) } else { i += 1 }
            }
        }
        return tokens
    }

    private static func readIdentifier(_ chars: [Character], _ i: inout Int) -> String {
        var result = ""
        while i < chars.count && chars[i] != "." && chars[i] != "[" {
            result.append(chars[i])
            i += 1
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func collectRecursive(node: Any, key: String, depth: Int, into output: inout [Any]) {
        guard depth <= maxDepth, output.count < maxCollectedNodes else { return }
        if let dict = node as? [String: Any] {
            if let value = dict[key], !(value is NSNull) {
                output.append(value)
                if output.count >= maxCollectedNodes { return }
            }
            for child in dict.values {
                collectRecursive(node: child, key: key, depth: depth + 1, into: &output)
                if output.count >= maxCollectedNodes { return }
            }
        } else if let arr = node as? [Any] {
            for element in arr {
                collectRecursive(node: element, key: key, depth: depth + 1, into: &output)
                if output.count >= maxCollectedNodes { return }
            }
        }
    }

    private static func stringify(_ value: Any) -> String? {
        if value is NSNull { return nil }
        if let str = value as? String { return str }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            let doubleVal = num.doubleValue
            if doubleVal.isFinite && floor(doubleVal) == doubleVal && abs(doubleVal) < Double(Int64.max) {
                return String(num.int64Value)
            }
            return num.stringValue
        }
        if let arr = value as? [Any] {
            let parts = arr.compactMap(stringify).filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        return nil
    }

    private static func stripPrefixModifiers(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("-") || s.hasPrefix("+") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.lowercased().hasPrefix("@json:") {
            s = String(s.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    private static func splitTrailingRegex(_ raw: String) -> (expr: String, pattern: String?, replacement: String, onlyFirst: Bool) {
        // Find the first `##` that is NOT inside `{{...}}`
        var depth = 0
        var idx = raw.startIndex
        var firstRegexIdx: String.Index? = nil
        while idx < raw.endIndex {
            let tail = raw[idx...]
            if tail.hasPrefix("{{") {
                depth += 1
                idx = raw.index(idx, offsetBy: 2)
                continue
            }
            if tail.hasPrefix("}}") && depth > 0 {
                depth -= 1
                idx = raw.index(idx, offsetBy: 2)
                continue
            }
            if depth == 0 && tail.hasPrefix("##") {
                firstRegexIdx = idx
                break
            }
            idx = raw.index(after: idx)
        }
        guard let splitIdx = firstRegexIdx else {
            return (raw.trimmingCharacters(in: .whitespacesAndNewlines), nil, "", false)
        }
        let expr = String(raw[..<splitIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
        let regexSection = String(raw[raw.index(splitIdx, offsetBy: 2)...])
        let parts = regexSection.components(separatedBy: "##")
        let pattern = parts.first.flatMap { $0.isEmpty ? nil : $0 }
        let onlyFirst = parts.count > 2 || raw.hasSuffix("###")
        var replacement = parts.count > 1 ? parts[1] : ""
        if onlyFirst {
            while replacement.hasSuffix("#") { replacement.removeLast() }
        }
        return (expr, pattern, replacement, onlyFirst)
    }

    private static func splitRuleCombinator(_ rule: String, separator: String) -> [String] {
        var parts: [String] = []
        var start = rule.startIndex
        var idx = rule.startIndex
        var inJSTag = false
        var inRegex = false
        var braceDepth = 0
        while idx < rule.endIndex {
            let tail = rule[idx...]
            let prefix4 = tail.prefix(4).lowercased()
            if !inJSTag && !inRegex && braceDepth == 0 && prefix4 == "@js:" {
                break
            }
            if !inJSTag && prefix4 == "<js>" {
                inJSTag = true
                idx = rule.index(idx, offsetBy: 4, limitedBy: rule.endIndex) ?? rule.endIndex
                continue
            }
            if inJSTag {
                if tail.prefix(5).lowercased() == "</js>" {
                    inJSTag = false
                    idx = rule.index(idx, offsetBy: 5, limitedBy: rule.endIndex) ?? rule.endIndex
                    continue
                }
                idx = rule.index(after: idx)
                continue
            }
            if tail.hasPrefix("{{") {
                braceDepth += 1
                idx = rule.index(idx, offsetBy: 2)
                continue
            }
            if tail.hasPrefix("}}") && braceDepth > 0 {
                braceDepth -= 1
                idx = rule.index(idx, offsetBy: 2)
                continue
            }
            if braceDepth == 0 && !inRegex && tail.hasPrefix("##") {
                inRegex = true
                idx = rule.index(idx, offsetBy: 2)
                continue
            }
            if braceDepth == 0 && !inRegex && tail.hasPrefix(separator) {
                parts.append(String(rule[start..<idx]))
                idx = rule.index(idx, offsetBy: separator.count)
                start = idx
                inRegex = false
                continue
            }
            idx = rule.index(after: idx)
        }
        parts.append(String(rule[start..<rule.endIndex]))
        return parts
    }
}
