import Foundation
import CryptoKit

/// State belongs to one source/request pipeline, never to the singleton engine.
/// A cancelled or finished request releases its variables together with this object.
public final class LegadoJSSession: @unchecked Sendable {
    public let sourceIdentifier: String
    public let timeLimit: TimeInterval
    fileprivate let executionLock = NSLock()
    fileprivate var variables: [String: String] = [:]
    fileprivate var remainingExecutionTime: TimeInterval = 1
    fileprivate var remainingEvaluations = 512
    private let stateLock = NSLock()
    private var cancelled = false
    private var failure: SourceScriptError?

    public init(sourceIdentifier: String, timeLimit: TimeInterval = 0.15, maxEvaluations: Int = 512, executionBudget: TimeInterval = 1.0) {
        self.sourceIdentifier = sourceIdentifier
        self.timeLimit = max(0.01, min(1, timeLimit))
        self.remainingEvaluations = max(1, maxEvaluations)
        self.remainingExecutionTime = max(0.05, executionBudget)
    }
    public var isCancelled: Bool {
        stateLock.lock(); defer { stateLock.unlock() }; return cancelled
    }
    public var firstFailure: SourceScriptError? {
        stateLock.lock(); defer { stateLock.unlock() }; return failure
    }
    fileprivate func record(_ error: SourceScriptError) {
        stateLock.lock(); defer { stateLock.unlock() }
        if failure == nil { failure = error }
    }
    public func cancel() {
        stateLock.lock(); cancelled = true; failure = .cancelled; stateLock.unlock()
        executionLock.lock(); variables.removeAll(); executionLock.unlock()
    }
}

/// Only bounded field/URL expressions are supported. Arbitrary JavaScript is not executed.
/// The iOS public JavaScriptCore API has no script termination operation, so this implementation
/// parses a whitelist AST instead of relying on private watchdog APIs or abandoned worker threads.
public final class LegadoJSEngine {
    public static let shared = LegadoJSEngine()
    @TaskLocal public static var currentSession: LegadoJSSession?
    private static let jsTagRegex = try? NSRegularExpression(pattern: "<js>([\\s\\S]*?)</js>", options: .caseInsensitive)
    private init() {}

    public static func identifier(for source: BookSource) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(source)) ?? Data(source.bookSourceUrl.utf8)
        return source.bookSourceUrl + "#" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    public func withSession<T>(source: BookSource, maxEvaluations: Int = 512, executionBudget: TimeInterval = 1.0, operation: () throws -> T) rethrows -> T {
        let identifier = Self.identifier(for: source)
        if let current = Self.currentSession, current.sourceIdentifier == identifier { return try operation() }
        let session = LegadoJSSession(sourceIdentifier: identifier, maxEvaluations: maxEvaluations, executionBudget: executionBudget)
        return try Self.$currentSession.withValue(session, operation: operation)
    }
    public func withSession<T>(source: BookSource, maxEvaluations: Int = 512, executionBudget: TimeInterval = 1.0, operation: () async throws -> T) async rethrows -> T {
        let identifier = Self.identifier(for: source)
        if let current = Self.currentSession, current.sourceIdentifier == identifier { return try await operation() }
        let session = LegadoJSSession(sourceIdentifier: identifier, maxEvaluations: maxEvaluations, executionBudget: executionBudget)
        return try await Self.$currentSession.withValue(session, operation: operation)
    }
    public func throwIfSessionFailed() throws {
        guard let failure = Self.currentSession?.firstFailure else { return }
        if failure == .cancelled { throw CancellationError() }
        throw failure
    }
    public func unsupportedReason(script: String) -> String? {
        do { var parser = try SourceExpressionParser(script); let program = try parser.program(); try Self.validate(program); return nil }
        catch { return error.localizedDescription }
    }
    private static func validate(_ program: [SourceExpressionStatement]) throws {
        let globals = Set([
            "String", "Number", "Boolean", "parseInt", "parseFloat", "isNaN", "isFinite",
            "encodeURIComponent", "decodeURIComponent", "encodeURI", "decodeURI", "atob", "btoa"
        ])
        let methods = Set([
            "trim", "trimStart", "trimEnd", "toLowerCase", "toUpperCase", "toString",
            "startsWith", "endsWith", "includes", "indexOf", "lastIndexOf",
            "substring", "substr", "slice", "charAt", "charCodeAt", "concat",
            "padStart", "padEnd", "repeat", "split", "join", "replace", "replaceAll",
            "match", "search", "test", "reverse", "flat"
        ])
        let native: [String: Set<String>] = [
            "java": ["put", "get", "encodeURI", "base64Encode", "base64Decode", "hexEncodeToString", "hexDecodeToString", "md5Encode", "md5Encode16", "sha256", "t2s", "s2t", "toNumChapter", "timeFormat", "log"],
            "cache": ["put", "get"],
            "Math": ["floor", "ceil", "round", "trunc", "abs", "min", "max", "pow", "random"],
            "JSON": ["parse", "stringify"],
            "Object": ["keys", "values", "entries"],
            "Date": ["now"]
        ]
        func visit(_ expression: SourceExpression) throws {
            switch expression {
            case .call(let callee, let arguments):
                if case .variable(let name) = callee {
                    guard globals.contains(name) else { throw SourceScriptError.unsupported("函数 \(name)") }
                } else if case .member(let base, let name, _) = callee {
                    if case .variable(let namespace) = base, let names = native[namespace] {
                        guard names.contains(name) else { throw SourceScriptError.unsupported("桥接 \(namespace).\(name)") }
                    } else { guard methods.contains(name) else { throw SourceScriptError.unsupported("方法 \(name)") }; try visit(base) }
                } else { throw SourceScriptError.unsupported("动态函数调用") }
                try arguments.forEach(visit)
            case .array(let values): try values.forEach(visit)
            case .object(let pairs): try pairs.forEach { try visit($0.1) }
            case .unary(_, let child): try visit(child)
            case .member(let child, let name, _):
                if case .variable(let namespace) = child, native[namespace] != nil {
                    throw SourceScriptError.unsupported("属性 \(namespace).\(name)")
                }
                try visit(child)
            case .binary(_, let left, let right), .index(let left, let right): try visit(left); try visit(right)
            case .conditional(let condition, let positive, let negative): try visit(condition); try visit(positive); try visit(negative)
            default: break
            }
        }
        func visitStatements(_ statements: [SourceExpressionStatement]) throws {
            for statement in statements {
                switch statement {
                case .expr(_, _, let expression, _):
                    try visit(expression)
                case .ifBranch(let condition, let thenBody, let elseBody):
                    try visit(condition)
                    try visitStatements(thenBody)
                    try visitStatements(elseBody)
                }
            }
        }
        try visitStatements(program)
    }
    public func evaluate(script: String, result: String? = nil, baseUrl: String = "", key: String = "", page: Int = 1,
                         session explicitSession: LegadoJSSession? = nil) -> String? {
        let session = explicitSession ?? Self.currentSession ?? LegadoJSSession(sourceIdentifier: "isolated:" + UUID().uuidString)
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return result }
        do {
            var parser = try SourceExpressionParser(trimmed)
            let program = try parser.program()
            try Self.validate(program)
            session.executionLock.lock(); defer { session.executionLock.unlock() }
            if session.isCancelled || Task.isCancelled { throw SourceScriptError.cancelled }
            if let failure = session.firstFailure { throw failure }
            guard session.remainingExecutionTime > 0, session.remainingEvaluations > 0 else { throw SourceScriptError.budgetExceeded }
            session.remainingEvaluations -= 1
            let started = ProcessInfo.processInfo.systemUptime
            defer { session.remainingExecutionTime -= ProcessInfo.processInfo.systemUptime - started }
            let evaluator = try SourceExpressionEvaluator(result: result, baseURL: baseUrl,
                sourceURL: session.sourceIdentifier.components(separatedBy: "#").first ?? baseUrl,
                key: key, page: page, storedVariables: session.variables,
                timeLimit: min(session.timeLimit, session.remainingExecutionTime), cancelled: { session.isCancelled })
            let output = try evaluator.run(program)
            session.variables = evaluator.storedVariables
            return output
        } catch let error as SourceScriptError { session.record(error); return nil }
        catch { session.record(.unsupported(error.localizedDescription)); return nil }
    }

    public func replacePattern(_ pattern: String, in text: String, with replacement: String, onlyFirst: Bool = false) -> String? {
        let session = Self.currentSession
        session?.executionLock.lock()
        defer { session?.executionLock.unlock() }
        do {
            if let session {
                if session.isCancelled || Task.isCancelled { throw SourceScriptError.cancelled }
                guard session.remainingExecutionTime > 0, session.remainingEvaluations > 0 else { throw SourceScriptError.budgetExceeded }
                session.remainingEvaluations -= 1
            }
            let started = ProcessInfo.processInfo.systemUptime
            defer { session?.remainingExecutionTime -= ProcessInfo.processInfo.systemUptime - started }
            let evaluator = try SourceExpressionEvaluator(result: text, baseURL: "", sourceURL: "", key: "", page: 1,
                storedVariables: [:], timeLimit: min(session?.timeLimit ?? 0.15, session?.remainingExecutionTime ?? 0.15),
                cancelled: { session?.isCancelled ?? false })
            if onlyFirst {
                return try evaluator.replaceFirstMatchOnly(text, pattern: pattern, replacement: replacement)
            }
            let expression = SourceExpression.call(.member(.literal(.text(text)), "replaceAll", optional: false),
                [.literal(.regex(pattern, "g")), .literal(.text(replacement))])
            return try evaluator.run([.expr(assignment: nil, compoundOp: nil, expression: expression, returns: true)])
        } catch let error as SourceScriptError {
            // Only escalate cancellation or exhausted session budget; a single regex complexity/syntax
            // failure on an optional field or cleanup rule must not poison the entire source session.
            switch error {
            case .cancelled:
                session?.record(error)
            case .budgetExceeded:
                if let session, (session.remainingExecutionTime <= 0 || session.remainingEvaluations <= 0) {
                    session.record(error)
                }
            case .unsupported:
                break
            }
            return nil
        } catch {
            return nil
        }
    }

    public func unsupportedRuleReason(_ rule: String?) -> String? {
        guard let rule else { return nil }
        guard rule.utf8.count <= 65_536 else { return SourceScriptError.budgetExceeded.localizedDescription }
        if !rule.contains("<") && !rule.contains("@") { return nil }
        for script in splitSelectorAndJS(rule).scripts {
            if let reason = unsupportedReason(script: script) { return reason }
        }
        return nil
    }

    public func hasInlineExpressions(_ template: String) -> Bool {
        guard template.contains("{{") else { return false }
        let plain = template.replacingOccurrences(of: "{{key}}", with: "").replacingOccurrences(of: "{{page}}", with: "")
        return plain.contains("{{")
    }

    /// Extracts top-level `{{...}}` inline expressions using balanced brace and template-literal scanning
    /// so expressions containing object literals (`{{JSON.stringify({k:key})}}`) or backtick templates
    /// (`{{`don't ${key}`}}`, `{{`a}}b`}}`) are validated and evaluated accurately.
    private static func extractInlineTemplateExpressions(in text: String) -> (items: [(fullRange: Range<String.Index>, expression: String)], hasUnclosed: Bool) {
        enum InlineScanMode {
            case expr(Int)
            case template
        }
        var items: [(Range<String.Index>, String)] = []
        var i = text.startIndex
        while i < text.endIndex {
            let next = text.index(after: i)
            if text[i] == "{", next < text.endIndex, text[next] == "{" {
                let start = i
                var cur = text.index(after: next)
                let exprStart = cur
                var stack: [InlineScanMode] = [.expr(1)]
                var inQuote: Character? = nil
                var closed = false
                scanLoop: while !closed, cur < text.endIndex, let mode = stack.last {
                    if stack.count > 128 { return (items, true) }
                    let ch = text[cur]
                    switch mode {
                    case .template:
                        if ch == "\\" {
                            let afterEsc = text.index(after: cur)
                            cur = afterEsc < text.endIndex ? text.index(after: afterEsc) : text.endIndex
                        } else if ch == "`" {
                            stack.removeLast()
                            cur = text.index(after: cur)
                        } else if ch == "$" {
                            let afterDollar = text.index(after: cur)
                            if afterDollar < text.endIndex, text[afterDollar] == "{" {
                                stack.append(.expr(1))
                                cur = text.index(after: afterDollar)
                            } else {
                                cur = afterDollar
                            }
                        } else {
                            cur = text.index(after: cur)
                        }
                    case .expr(let braceDepth):
                        if let q = inQuote {
                            if ch == "\\" {
                                let afterEsc = text.index(after: cur)
                                cur = afterEsc < text.endIndex ? text.index(after: afterEsc) : text.endIndex
                                continue scanLoop
                            }
                            if ch == q { inQuote = nil }
                            cur = text.index(after: cur)
                        } else if ch == "\"" || ch == "'" {
                            inQuote = ch
                            cur = text.index(after: cur)
                        } else if ch == "`" {
                            stack.append(.template)
                            cur = text.index(after: cur)
                        } else if ch == "{" {
                            stack[stack.count - 1] = .expr(braceDepth + 1)
                            cur = text.index(after: cur)
                        } else if ch == "}" {
                            if stack.count == 1 && braceDepth == 1 {
                                let afterFirst = text.index(after: cur)
                                if afterFirst < text.endIndex, text[afterFirst] == "}" {
                                    let fullEnd = text.index(after: afterFirst)
                                    let expr = String(text[exprStart..<cur]).trimmingCharacters(in: .whitespacesAndNewlines)
                                    items.append((start..<fullEnd, expr))
                                    i = fullEnd
                                    closed = true
                                    break scanLoop
                                }
                                cur = afterFirst
                            } else if braceDepth == 1 {
                                // Closes `${...}` inside a nested backtick template
                                stack.removeLast()
                                cur = text.index(after: cur)
                            } else {
                                stack[stack.count - 1] = .expr(braceDepth - 1)
                                cur = text.index(after: cur)
                            }
                        } else {
                            cur = text.index(after: cur)
                        }
                    }
                }
                if !closed {
                    return (items, true)
                }
                continue
            }
            i = next
        }
        return (items, false)
    }

    public func unsupportedURLTemplateReason(_ template: String) -> String? {
        guard template.utf8.count <= 16_384 else { return SourceScriptError.budgetExceeded.localizedDescription }
        if let reason = unsupportedRuleReason(template) { return reason }
        let basePart = splitSelectorAndJS(template).selector
        if basePart.contains("{{") {
            let extracted = Self.extractInlineTemplateExpressions(in: basePart)
            if extracted.hasUnclosed {
                return SourceScriptError.unsupported("未闭合的内联模板 {{...}}").localizedDescription
            }
            for item in extracted.items {
                if item.expression != "key" && item.expression != "page",
                   let reason = unsupportedReason(script: item.expression) {
                    return reason
                }
            }
        }
        return nil
    }

    /// Splits a Legado rule into `(selectorPart, [jsSnippets])` if it contains `@js:` or `<js>...</js>`.
    public func splitSelectorAndJS(_ rawRule: String) -> (selector: String, scripts: [String]) {
        guard rawRule.utf8.count <= 65_536 else { Self.currentSession?.record(.budgetExceeded); return ("", []) }
        var working = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        if !working.contains("<") && !working.contains("@") {
            return (working, [])
        }
        var scripts: [String] = []
        
        // Extract <js>...</js> blocks
        if working.range(of: "<js>", options: .caseInsensitive) != nil, let regex = Self.jsTagRegex {
            let matches = regex.matches(in: working, range: NSRange(working.startIndex..., in: working))
            for m in matches {
                if let r = Range(m.range(at: 1), in: working) {
                    scripts.append(String(working[r]))
                }
            }
            working = regex.stringByReplacingMatches(in: working, range: NSRange(working.startIndex..., in: working), withTemplate: "")
        }
        
        // Extract trailing @js:...
        if let jsRange = working.range(of: "@js:", options: .caseInsensitive) {
            let jsCode = String(working[jsRange.upperBound...])
            let trimmedJS = jsCode.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedJS.hasPrefix("##") {
                working = String(working[..<jsRange.lowerBound]) + trimmedJS
            } else {
                scripts.append(jsCode)
                working = String(working[..<jsRange.lowerBound])
            }
        }
        
        return (working.trimmingCharacters(in: .whitespacesAndNewlines), scripts)
    }
    
    /// Evaluates inline `{{...}}` expressions as well as `@js:` / `<js>` blocks inside URL templates (like `searchUrl`).
    public func renderUrlTemplate(_ template: String, baseUrl: String, key: String, page: Int = 1, encodedKeyOverride: String? = nil) -> String {
        guard template.utf8.count <= 16_384 else { Self.currentSession?.record(.budgetExceeded); return "" }
        let (basePart, scripts) = splitSelectorAndJS(template)
        var rendered = basePart
        
        // Replace {{...}} expressions left-to-right (preserving java.put/java.get side-effect order)
        if rendered.contains("{{") {
            let extracted = Self.extractInlineTemplateExpressions(in: rendered)
            var replacements: [(Range<String.Index>, String)] = []
            var allowedQueryValue = CharacterSet.alphanumerics
            allowedQueryValue.insert(charactersIn: "-._~")
            for item in extracted.items {
                let expr = item.expression
                if expr == "key" {
                    let encoded = encodedKeyOverride ?? (key.addingPercentEncoding(withAllowedCharacters: allowedQueryValue) ?? key)
                    replacements.append((item.fullRange, encoded))
                } else if expr == "page" {
                    replacements.append((item.fullRange, "\(page)"))
                } else if let jsOut = evaluate(script: expr, result: key, baseUrl: baseUrl, key: key, page: page) {
                    replacements.append((item.fullRange, jsOut))
                }
            }
            for (range, value) in replacements.reversed() {
                rendered.replaceSubrange(range, with: value)
            }
        }
        
        for script in scripts {
            if let jsOut = evaluate(script: script, result: rendered, baseUrl: baseUrl, key: key, page: page) {
                rendered = jsOut
            }
        }
        return rendered
    }
}
