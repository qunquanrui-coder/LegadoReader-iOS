import Foundation
import CoreFoundation
import CryptoKit

/// A deliberately bounded expression & control-flow language for community-source field/URL transforms.
/// Source text is parsed into this AST; it is never passed to eval/JavaScriptCore.
/// No user functions, loops, dynamic code or arbitrary object methods exist in the language.
public enum SourceScriptError: LocalizedError, Equatable {
    case unsupported(String)
    case budgetExceeded
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .unsupported(let detail): return "书源脚本暂不支持：\(detail)"
        case .budgetExceeded: return "书源脚本超出执行或数据预算，已停止。"
        case .cancelled: return "书源脚本已取消。"
        }
    }
}

enum SourceExpressionValue {
    case text(String), number(Double), bool(Bool), array([SourceExpressionValue])
    case object([String: SourceExpressionValue]), regex(String, String), null

    var string: String {
        switch self {
        case .text(let text): return text
        case .number(let number): return number.isFinite && number.rounded() == number ? String(format: "%.0f", number) : String(number)
        case .bool(let value): return value ? "true" : "false"
        case .array(let values): return values.map { $0 == .null ? "" : $0.string }.joined(separator: ",")
        case .object: return "[object Object]"
        case .regex(let pattern, let flags): return "/\(pattern)/\(flags)"
        case .null: return ""
        }
    }
    var numeric: Double { Double(string) ?? (string.isEmpty ? 0 : .nan) }
    var truthy: Bool {
        switch self {
        case .null: return false
        case .bool(let value): return value
        case .number(let value): return value != 0 && !value.isNaN
        case .text(let value): return !value.isEmpty
        default: return true
        }
    }
}

extension SourceExpressionValue: Equatable {}

indirect enum SourceExpression {
    case literal(SourceExpressionValue)
    case variable(String)
    case array([SourceExpression])
    case object([(String, SourceExpression)])
    case unary(String, SourceExpression)
    case binary(String, SourceExpression, SourceExpression)
    case conditional(SourceExpression, SourceExpression, SourceExpression)
    case member(SourceExpression, String, optional: Bool)
    case index(SourceExpression, SourceExpression)
    case call(SourceExpression, [SourceExpression])
}

indirect enum SourceExpressionStatement {
    case expr(assignment: String?, compoundOp: String?, expression: SourceExpression, returns: Bool)
    case ifBranch(condition: SourceExpression, thenBody: [SourceExpressionStatement], elseBody: [SourceExpressionStatement])
}

struct SourceExpressionParser {
    enum Token: Equatable {
        case word(String)
        case text(String)
        case number(Double)
        case regex(String, String)
        case template([TemplatePart])
        case symbol(String)
        case newline
        case end
    }

    enum TemplatePart: Equatable {
        case literal(String)
        case expression(String)
    }

    static let maxASTDepth = 48
    private var tokens: [Token] = []
    private var position = 0
    private var depth = 0
    private static let denied = Set(["while", "for", "do", "function", "class", "new", "eval", "Function", "Proxy", "Reflect", "this", "globalThis", "window", "self", "import", "export", "with", "try", "throw", "async", "await", "yield", "delete"])

    init(_ script: String, initialDepth: Int = 0) throws {
        guard initialDepth <= 32 else { throw SourceScriptError.budgetExceeded }
        self.depth = initialDepth
        guard script.utf8.count <= 16_384 else { throw SourceScriptError.budgetExceeded }
        let characters = Array(script)
        var index = 0
        var canStartLiteral = true
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "$" }
        while index < characters.count {
            if tokens.count >= 4096 { throw SourceScriptError.budgetExceeded }
            let c = characters[index]
            if c == "\n" || c == "\r" {
                if tokens.last != .newline {
                    tokens.append(.newline)
                }
                canStartLiteral = true
                index += 1
                continue
            }
            if c.isWhitespace { index += 1; continue }
            if c == "/", index + 1 < characters.count, characters[index + 1] == "/" {
                index += 2
                while index < characters.count && characters[index] != "\n" && characters[index] != "\r" { index += 1 }
                continue
            }
            if c == "/", index + 1 < characters.count, characters[index + 1] == "*" {
                index += 2
                while index + 1 < characters.count && !(characters[index] == "*" && characters[index + 1] == "/") { index += 1 }
                guard index + 1 < characters.count else { throw SourceScriptError.unsupported("未结束的注释") }
                index += 2; continue
            }
            if c == "\"" || c == "'" {
                let quote = c
                index += 1
                var value = ""
                while index < characters.count && characters[index] != quote {
                    if characters[index] == "\\" {
                        index += 1
                        guard index < characters.count else { throw SourceScriptError.unsupported("未结束的字符串") }
                        switch characters[index] {
                        case "n": value += "\n"
                        case "r": value += "\r"
                        case "t": value += "\t"
                        case "u":
                            guard index + 4 < characters.count,
                                  let number = UInt32(String(characters[(index + 1)...(index + 4)]), radix: 16),
                                  let scalar = UnicodeScalar(number) else { throw SourceScriptError.unsupported("Unicode 转义") }
                            value.unicodeScalars.append(scalar); index += 4
                        default: value.append(characters[index])
                        }
                    } else { value.append(characters[index]) }
                    index += 1
                }
                guard index < characters.count else { throw SourceScriptError.unsupported("未结束的字符串") }
                index += 1; tokens.append(.text(value)); canStartLiteral = false; continue
            }
            if c == "`" {
                index += 1
                var parts: [TemplatePart] = []
                var currentLiteral = ""
                while index < characters.count && characters[index] != "`" {
                    if characters[index] == "\\" {
                        index += 1
                        guard index < characters.count else { throw SourceScriptError.unsupported("未结束的模板字符串") }
                        switch characters[index] {
                        case "n": currentLiteral += "\n"
                        case "r": currentLiteral += "\r"
                        case "t": currentLiteral += "\t"
                        case "u":
                            guard index + 4 < characters.count,
                                  let number = UInt32(String(characters[(index + 1)...(index + 4)]), radix: 16),
                                  let scalar = UnicodeScalar(number) else { throw SourceScriptError.unsupported("Unicode 转义") }
                            currentLiteral.unicodeScalars.append(scalar)
                            index += 4
                        default: currentLiteral.append(characters[index])
                        }
                        index += 1
                        continue
                    }
                    if characters[index] == "$", index + 1 < characters.count, characters[index + 1] == "{" {
                        if !currentLiteral.isEmpty {
                            parts.append(.literal(currentLiteral))
                            currentLiteral = ""
                        }
                        index += 2
                        enum TemplateScanMode {
                            case expr(Int)
                            case template
                        }
                        var scanStack: [TemplateScanMode] = [.expr(1)]
                        var exprText = ""
                        var inQuote: Character? = nil
                        while index < characters.count, let mode = scanStack.last {
                            guard scanStack.count <= 128 else { throw SourceScriptError.budgetExceeded }
                            let ch = characters[index]
                            switch mode {
                            case .template:
                                if ch == "\\" {
                                    exprText.append(ch)
                                    if index + 1 < characters.count {
                                        index += 1
                                        exprText.append(characters[index])
                                    }
                                    index += 1
                                } else if ch == "`" {
                                    exprText.append(ch)
                                    scanStack.removeLast()
                                    index += 1
                                } else if ch == "$", index + 1 < characters.count, characters[index + 1] == "{" {
                                    exprText.append("$")
                                    exprText.append("{")
                                    scanStack.append(.expr(1))
                                    index += 2
                                } else {
                                    exprText.append(ch)
                                    index += 1
                                }
                            case .expr(let braceDepth):
                                if let q = inQuote {
                                    exprText.append(ch)
                                    if ch == "\\" && index + 1 < characters.count {
                                        index += 1
                                        exprText.append(characters[index])
                                    } else if ch == q {
                                        inQuote = nil
                                    }
                                    index += 1
                                } else if ch == "\"" || ch == "'" {
                                    inQuote = ch
                                    exprText.append(ch)
                                    index += 1
                                } else if ch == "`" {
                                    exprText.append(ch)
                                    scanStack.append(.template)
                                    index += 1
                                } else if ch == "/", index + 1 < characters.count, characters[index + 1] == "/" {
                                    exprText.append("/")
                                    exprText.append("/")
                                    index += 2
                                    while index < characters.count && characters[index] != "\n" && characters[index] != "\r" {
                                        exprText.append(characters[index])
                                        index += 1
                                    }
                                } else if ch == "/", index + 1 < characters.count, characters[index + 1] == "*" {
                                    exprText.append("/")
                                    exprText.append("*")
                                    index += 2
                                    while index + 1 < characters.count && !(characters[index] == "*" && characters[index + 1] == "/") {
                                        exprText.append(characters[index])
                                        index += 1
                                    }
                                    if index + 1 < characters.count {
                                        exprText.append("*")
                                        exprText.append("/")
                                        index += 2
                                    }
                                } else if ch == "{" {
                                    scanStack[scanStack.count - 1] = .expr(braceDepth + 1)
                                    exprText.append(ch)
                                    index += 1
                                } else if ch == "}" {
                                    if braceDepth == 1 {
                                        scanStack.removeLast()
                                        index += 1
                                        if !scanStack.isEmpty {
                                            exprText.append(ch)
                                        }
                                    } else {
                                        scanStack[scanStack.count - 1] = .expr(braceDepth - 1)
                                        exprText.append(ch)
                                        index += 1
                                    }
                                } else {
                                    exprText.append(ch)
                                    index += 1
                                }
                            }
                        }
                        guard scanStack.isEmpty else { throw SourceScriptError.unsupported("未结束的模板插值") }
                        parts.append(.expression(exprText))
                        continue
                    }
                    currentLiteral.append(characters[index])
                    index += 1
                }
                guard index < characters.count else { throw SourceScriptError.unsupported("未结束的模板字符串") }
                if !currentLiteral.isEmpty || parts.isEmpty {
                    parts.append(.literal(currentLiteral))
                }
                index += 1
                tokens.append(.template(parts))
                canStartLiteral = false
                continue
            }
            if c.isNumber || (c == "." && index + 1 < characters.count && characters[index + 1].isNumber) {
                let start = index
                while index < characters.count && (characters[index].isNumber || characters[index] == ".") { index += 1 }
                guard let number = Double(String(characters[start..<index])), number.isFinite else { throw SourceScriptError.unsupported("数字") }
                tokens.append(.number(number)); canStartLiteral = false; continue
            }
            if c.isLetter || c == "_" || c == "$" {
                let start = index
                while index < characters.count && isWord(characters[index]) { index += 1 }
                let word = String(characters[start..<index])
                guard !Self.denied.contains(word) else { throw SourceScriptError.unsupported("循环、函数或动态执行（\(word)）") }
                tokens.append(.word(word))
                canStartLiteral = ["var", "let", "const", "return", "else"].contains(word)
                continue
            }
            if c == "/" && canStartLiteral {
                index += 1
                var pattern = ""
                var inClass = false
                while index < characters.count {
                    let value = characters[index]
                    if value == "\\" {
                        guard index + 1 < characters.count else { throw SourceScriptError.unsupported("正则转义") }
                        pattern.append(value); index += 1; pattern.append(characters[index]); index += 1; continue
                    }
                    if value == "[" { inClass = true }
                    if value == "]" { inClass = false }
                    if value == "/" && !inClass { break }
                    pattern.append(value); index += 1
                }
                guard index < characters.count, pattern.utf8.count <= 512 else { throw SourceScriptError.unsupported("正则长度或结束符") }
                index += 1
                var flags = ""
                while index < characters.count && characters[index].isLetter { flags.append(characters[index]); index += 1 }
                guard flags.allSatisfy({ "gims".contains($0) }) else { throw SourceScriptError.unsupported("正则标记") }
                tokens.append(.regex(pattern, flags)); canStartLiteral = false; continue
            }
            let nextThree = String(characters[index..<min(index + 3, characters.count)])
            let nextTwo = String(characters[index..<min(index + 2, characters.count)])
            let symbol: String
            if ["===", "!=="].contains(nextThree) { symbol = nextThree; index += 3 }
            else if ["&&", "||", "??", "?.", "==", "!=", "<=", ">=", "+=", "-=", "*="].contains(nextTwo) { symbol = nextTwo; index += 2 }
            else if "()[]{};,.?:+-*/%!<>=".contains(c) { symbol = String(c); index += 1 }
            else { throw SourceScriptError.unsupported("符号 \(c)") }
            tokens.append(.symbol(symbol))
            canStartLiteral = ![")", "]", "}", "."].contains(symbol)
        }
        tokens.append(.end)
    }

    private var current: Token { tokens[position] }

    private mutating func skipNewlines() {
        while current == .newline { position += 1 }
    }

    private mutating func take(_ symbol: String) -> Bool {
        if current == .symbol(symbol) { position += 1; return true }; return false
    }

    private mutating func expect(_ symbol: String) throws {
        skipNewlines()
        guard take(symbol) else { throw SourceScriptError.unsupported("预期 \(symbol)") }
    }

    mutating func program() throws -> [SourceExpressionStatement] {
        var result: [SourceExpressionStatement] = []
        while true {
            skipNewlines()
            if take(";") { continue }
            if current == .end { break }
            guard result.count < 128 else { throw SourceScriptError.budgetExceeded }
            result.append(try parseStatement())
        }
        return result
    }

    private mutating func parseStatement() throws -> SourceExpressionStatement {
        depth += 1
        defer { depth -= 1 }
        guard depth <= 32 else { throw SourceScriptError.budgetExceeded }
        skipNewlines()

        if current == .word("if") {
            position += 1
            try expect("(")
            let (cond, _) = try expression()
            try expect(")")
            let thenBody = try parseBlockOrSingleStatement()
            var elseBody: [SourceExpressionStatement] = []
            let saved = position
            skipNewlines()
            if current == .word("else") {
                position += 1
                elseBody = try parseBlockOrSingleStatement()
            } else {
                position = saved
            }
            return .ifBranch(condition: cond, thenBody: thenBody, elseBody: elseBody)
        }

        var assignment: String?
        var compoundOp: String?
        var returns = false
        if case .word(let word) = current, ["var", "let", "const"].contains(word) {
            position += 1
            guard case .word(let name) = current else { throw SourceScriptError.unsupported("变量名") }
            position += 1; assignment = name; try expect("=")
        } else if current == .word("return") {
            position += 1; returns = true
        } else if case .word(let name) = current, position + 1 < tokens.count {
            if tokens[position + 1] == .symbol("=") {
                assignment = name; position += 2
            } else if case .symbol(let op) = tokens[position + 1], ["+=", "-=", "*="].contains(op) {
                assignment = name; compoundOp = op; position += 2
            }
        }
        let (value, _) = try expression()
        let stmt = SourceExpressionStatement.expr(assignment: assignment, compoundOp: compoundOp, expression: value, returns: returns)
        try consumeStatementTerminator()
        return stmt
    }

    private mutating func consumeStatementTerminator() throws {
        if current == .symbol(";") { position += 1; return }
        if current == .newline { skipNewlines(); return }
        if current == .end || current == .symbol("}") { return }
        throw SourceScriptError.unsupported("语句分隔或复合语句")
    }

    private mutating func parseBlockOrSingleStatement() throws -> [SourceExpressionStatement] {
        skipNewlines()
        if take("{") {
            var stmts: [SourceExpressionStatement] = []
            while true {
                skipNewlines()
                if take(";") { continue }
                if take("}") { break }
                guard current != .end else { throw SourceScriptError.unsupported("未闭合的代码块") }
                guard stmts.count < 128 else { throw SourceScriptError.budgetExceeded }
                stmts.append(try parseStatement())
            }
            return stmts
        }
        return [try parseStatement()]
    }

    private mutating func expression(_ minimum: Int = 0) throws -> (expr: SourceExpression, height: Int) {
        depth += 1
        defer { depth -= 1 }
        guard depth <= 32 else { throw SourceScriptError.budgetExceeded }
        skipNewlines()
        var value: SourceExpression
        var height: Int
        if take("!") {
            let child = try expression(9)
            value = .unary("!", child.expr)
            height = child.height + 1
        } else if take("-") {
            let child = try expression(9)
            value = .unary("-", child.expr)
            height = child.height + 1
        } else if take("+") {
            let child = try expression(9)
            value = .unary("+", child.expr)
            height = child.height + 1
        } else {
            (value, height) = try primary()
        }
        guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
        let precedence = [
            "??": 1, "||": 2, "&&": 3,
            "==": 4, "!=": 4, "===": 4, "!==": 4,
            "<": 5, ">": 5, "<=": 5, ">=": 5,
            "+": 6, "-": 6,
            "*": 7, "/": 7, "%": 7
        ]
        while true {
            let saved = position
            // Only allow line-continuation before binary operators if next non-newline token is a binary operator
            if current == .newline {
                // Do not greedily cross newline for `+`/`-` because next line may start a unary statement
                break
            }
            guard case .symbol(let op) = current, let rank = precedence[op], rank >= minimum else {
                position = saved
                break
            }
            position += 1
            let rhs = try expression(rank + 1)
            value = .binary(op, value, rhs.expr)
            height = max(height, rhs.height) + 1
            guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
        }
        if minimum == 0 && take("?") {
            let positive = try expression(); try expect(":")
            let negative = try expression()
            value = .conditional(value, positive.expr, negative.expr)
            height = max(height, max(positive.height, negative.height)) + 1
            guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
        }
        return (value, height)
    }

    private mutating func primary() throws -> (expr: SourceExpression, height: Int) {
        skipNewlines()
        var value: SourceExpression
        var height = 1
        switch current {
        case .text(let text): value = .literal(.text(text)); position += 1
        case .number(let number): value = .literal(.number(number)); position += 1
        case .regex(let pattern, let flags): value = .literal(.regex(pattern, flags)); position += 1
        case .template(let parts):
            position += 1
            var combined: SourceExpression? = nil
            var combinedHeight = 1
            for part in parts {
                let piece: SourceExpression
                let pieceHeight: Int
                switch part {
                case .literal(let lit):
                    piece = .literal(.text(lit))
                    pieceHeight = 1
                case .expression(let rawExpr):
                    var sub = try SourceExpressionParser(rawExpr, initialDepth: depth + 1)
                    let parsed = try sub.expression()
                    sub.skipNewlines()
                    guard sub.current == .end else { throw SourceScriptError.unsupported("模板插值表达式") }
                    piece = parsed.expr
                    pieceHeight = parsed.height + 1
                }
                if let existing = combined {
                    combined = .binary("+", existing, piece)
                    combinedHeight = max(combinedHeight, pieceHeight) + 1
                } else {
                    combined = piece
                    combinedHeight = pieceHeight
                }
                guard combinedHeight <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
            }
            value = combined ?? .literal(.text(""))
            height = combinedHeight
        case .word(let word):
            position += 1
            if word == "true" || word == "false" { value = .literal(.bool(word == "true")) }
            else if word == "null" || word == "undefined" { value = .literal(.null) }
            else { value = .variable(word) }
        case .symbol("("):
            position += 1; (value, height) = try expression(); try expect(")")
        case .symbol("["):
            position += 1
            var values: [SourceExpression] = []
            var maxChildHeight = 0
            skipNewlines()
            while current != .symbol("]") {
                if current == .symbol(",") { values.append(.literal(.null)); position += 1; skipNewlines(); continue }
                let item = try expression()
                values.append(item.expr)
                maxChildHeight = max(maxChildHeight, item.height)
                skipNewlines()
                if !take(",") { break }
                skipNewlines()
            }
            try expect("]")
            value = .array(values)
            height = maxChildHeight + 1
            guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
        case .symbol("{"):
            position += 1
            var pairs: [(String, SourceExpression)] = []
            var maxChildHeight = 0
            skipNewlines()
            while current != .symbol("}") {
                guard pairs.count < 128 else { throw SourceScriptError.budgetExceeded }
                let key: String
                switch current {
                case .word(let w): key = w; position += 1
                case .text(let t): key = t; position += 1
                case .number(let n): key = SourceExpressionValue.number(n).string; position += 1
                default: throw SourceScriptError.unsupported("对象属性键")
                }
                try expect(":")
                let item = try expression()
                pairs.append((key, item.expr))
                maxChildHeight = max(maxChildHeight, item.height)
                skipNewlines()
                if !take(",") { break }
                skipNewlines()
            }
            try expect("}")
            value = .object(pairs)
            height = maxChildHeight + 1
            guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
        default: throw SourceScriptError.unsupported("表达式")
        }
        while true {
            if take(".") {
                skipNewlines()
                guard case .word(let name) = current else { throw SourceScriptError.unsupported("属性名") }
                position += 1
                value = .member(value, name, optional: false)
                height += 1
                guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
            } else if take("?.") {
                skipNewlines()
                guard case .word(let name) = current else { throw SourceScriptError.unsupported("可选链属性名") }
                position += 1
                value = .member(value, name, optional: true)
                height += 1
                guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
            } else if take("[") {
                let index = try expression(); try expect("]")
                value = .index(value, index.expr)
                height = max(height, index.height) + 1
                guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
            } else if take("(") {
                var arguments: [SourceExpression] = []
                var maxArgHeight = 0
                skipNewlines()
                if current != .symbol(")") {
                    repeat {
                        let arg = try expression()
                        arguments.append(arg.expr)
                        maxArgHeight = max(maxArgHeight, arg.height)
                        guard arguments.count <= 16 else { throw SourceScriptError.budgetExceeded }
                        skipNewlines()
                    } while take(",")
                }
                try expect(")")
                value = .call(value, arguments)
                height = max(height, maxArgHeight) + 1
                guard height <= Self.maxASTDepth else { throw SourceScriptError.budgetExceeded }
            } else { break }
        }
        return (value, height)
    }
}

final class SourceExpressionEvaluator {
    static let maximumStringLength = 2_000_000
    static let maximumEvalDepth = 64
    private static let reservedNames = Set([
        "java", "cache", "Math", "JSON", "Object", "Date",
        "String", "Number", "Boolean", "parseInt", "parseFloat", "isNaN", "isFinite",
        "encodeURIComponent", "decodeURIComponent", "encodeURI", "decodeURI", "atob", "btoa"
    ])
    private let deadline: TimeInterval
    private var remaining = 8192
    private var evalDepth = 0
    private let cancelled: () -> Bool
    private var locals: [String: SourceExpressionValue]
    var storedVariables: [String: String]

    init(result: String?, baseURL: String, sourceURL: String, key: String, page: Int,
         storedVariables: [String: String], timeLimit: TimeInterval, cancelled: @escaping () -> Bool) throws {
        deadline = ProcessInfo.processInfo.systemUptime + max(0.01, min(1, timeLimit))
        self.cancelled = cancelled
        self.storedVariables = storedVariables
        guard [result ?? "", baseURL, sourceURL, key].allSatisfy({ $0.utf16.count <= Self.maximumStringLength }) else { throw SourceScriptError.budgetExceeded }
        locals = ["result": .text(result ?? ""), "src": .text(result ?? ""), "baseUrl": .text(baseURL),
                  "sourceUrl": .text(sourceURL), "key": .text(key), "page": .number(Double(page))]
    }
    private func tick() throws {
        remaining -= 1
        if cancelled() || Task.isCancelled { throw SourceScriptError.cancelled }
        if remaining < 0 || ProcessInfo.processInfo.systemUptime > deadline { throw SourceScriptError.budgetExceeded }
    }
    private func bounded(_ string: String) throws -> SourceExpressionValue {
        guard string.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
        return .text(string)
    }
    private func estimatedUTF16Budget(
        of value: SourceExpressionValue,
        depth: Int = 0,
        limit: Int = SourceExpressionEvaluator.maximumStringLength
    ) throws -> Int {
        try tick()
        guard depth <= 24, limit >= 0 else { throw SourceScriptError.budgetExceeded }
        switch value {
        case .text(let s):
            guard s.utf16.count <= limit else { throw SourceScriptError.budgetExceeded }
            return s.utf16.count
        case .number:
            guard 24 <= limit else { throw SourceScriptError.budgetExceeded }
            return 24
        case .bool:
            guard 5 <= limit else { throw SourceScriptError.budgetExceeded }
            return 5
        case .null:
            return 0
        case .regex(let pattern, let flags):
            let len = pattern.utf16.count + flags.utf16.count + 2
            guard len <= limit else { throw SourceScriptError.budgetExceeded }
            return len
        case .array(let items):
            var total = 0
            for (idx, item) in items.enumerated() {
                if idx > 0 { total += 1 }
                guard total <= limit else { throw SourceScriptError.budgetExceeded }
                total += try estimatedUTF16Budget(of: item, depth: depth + 1, limit: limit - total)
                guard total <= limit else { throw SourceScriptError.budgetExceeded }
            }
            return total
        case .object(let dict):
            var total = 2
            guard total <= limit else { throw SourceScriptError.budgetExceeded }
            for (k, v) in dict {
                total += k.utf16.count + 4
                guard total <= limit else { throw SourceScriptError.budgetExceeded }
                total += try estimatedUTF16Budget(of: v, depth: depth + 1, limit: limit - total)
                guard total <= limit else { throw SourceScriptError.budgetExceeded }
            }
            return total
        }
    }
    private func boundedString(_ value: SourceExpressionValue) throws -> String {
        _ = try estimatedUTF16Budget(of: value)
        return try bounded(value.string).string
    }
    func run(_ program: [SourceExpressionStatement]) throws -> String? {
        let outcome = try executeStatements(program)
        try tick()
        guard outcome.value != .null else { return nil }
        return try boundedString(outcome.value)
    }

    private func executeStatements(_ statements: [SourceExpressionStatement]) throws -> (value: SourceExpressionValue, returned: Bool) {
        evalDepth += 1
        defer { evalDepth -= 1 }
        guard evalDepth <= Self.maximumEvalDepth else { throw SourceScriptError.budgetExceeded }
        var lastValue: SourceExpressionValue = .null
        for statement in statements {
            try tick()
            switch statement {
            case .expr(let assignment, let compoundOp, let expression, let returns):
                let evaluated = try evaluate(expression)
                let finalValue: SourceExpressionValue
                if let name = assignment, let compoundOp {
                    let prev = locals[name] ?? .null
                    switch compoundOp {
                    case "+=":
                        if case .text = prev { finalValue = try concatenate(prev.string, evaluated.string) }
                        else if case .text = evaluated { finalValue = try concatenate(prev.string, evaluated.string) }
                        else { finalValue = .number(prev.numeric + evaluated.numeric) }
                    case "-=": finalValue = .number(prev.numeric - evaluated.numeric)
                    case "*=": finalValue = .number(prev.numeric * evaluated.numeric)
                    default: throw SourceScriptError.unsupported("复合赋值 \(compoundOp)")
                    }
                } else {
                    finalValue = evaluated
                }
                lastValue = finalValue
                if let name = assignment {
                    guard !Self.reservedNames.contains(name) else { throw SourceScriptError.unsupported("覆盖内置名称") }
                    locals[name] = finalValue
                }
                if returns {
                    return (lastValue, true)
                }
            case .ifBranch(let condition, let thenBody, let elseBody):
                let condValue = try evaluate(condition)
                let branch = condValue.truthy ? thenBody : elseBody
                if !branch.isEmpty {
                    let outcome = try executeStatements(branch)
                    lastValue = outcome.value
                    if outcome.returned {
                        return outcome
                    }
                }
            }
        }
        return (lastValue, false)
    }

    private func evaluate(_ expression: SourceExpression) throws -> SourceExpressionValue {
        evalDepth += 1
        defer { evalDepth -= 1 }
        guard evalDepth <= Self.maximumEvalDepth else { throw SourceScriptError.budgetExceeded }
        try tick()
        switch expression {
        case .literal(let value): return value
        case .variable(let name): return locals[name] ?? .null
        case .array(let values):
            var result: [SourceExpressionValue] = []
            var length = 0
            for value in values {
                try tick()
                let item = try evaluate(value)
                length += item.string.utf16.count + 1
                guard result.count < 4096, length <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                result.append(item)
            }
            return .array(result)
        case .object(let pairs):
            var dict: [String: SourceExpressionValue] = [:]
            var length = 0
            for (k, vExpr) in pairs {
                try tick()
                let item = try evaluate(vExpr)
                length += k.utf16.count + item.string.utf16.count + 4
                guard dict.count < 128, length <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                dict[k] = item
            }
            return .object(dict)
        case .unary(let op, let child):
            let value = try evaluate(child)
            return op == "!" ? .bool(!value.truthy) : .number(op == "-" ? -value.numeric : value.numeric)
        case .conditional(let condition, let positive, let negative): return try evaluate(evaluate(condition).truthy ? positive : negative)
        case .binary(let op, let lhs, let rhs):
            let left = try evaluate(lhs)
            if op == "??" { return left == .null ? try evaluate(rhs) : left }
            if op == "||" { return left.truthy ? left : try evaluate(rhs) }
            if op == "&&" { return left.truthy ? try evaluate(rhs) : left }
            let right = try evaluate(rhs)
            switch op {
            case "+":
                if case .text = left { return try concatenate(left.string, right.string) }
                if case .text = right { return try concatenate(left.string, right.string) }
                return .number(left.numeric + right.numeric)
            case "-": return .number(left.numeric - right.numeric)
            case "*": return .number(left.numeric * right.numeric)
            case "/": return .number(left.numeric / right.numeric)
            case "%": return .number(left.numeric.truncatingRemainder(dividingBy: right.numeric))
            case "==", "===": return .bool(left == right || (op == "==" && left.string == right.string))
            case "!=", "!==": return .bool(!(left == right || (op == "!=" && left.string == right.string)))
            case "<": return .bool(left.numeric < right.numeric)
            case ">": return .bool(left.numeric > right.numeric)
            case "<=": return .bool(left.numeric <= right.numeric)
            case ">=": return .bool(left.numeric >= right.numeric)
            default: throw SourceScriptError.unsupported("运算符")
            }
        case .member(let base, let name, let optional):
            let value = try evaluate(base)
            if value == .null && optional { return .null }
            if name == "length" {
                if case .array(let values) = value { return .number(Double(values.count)) }
                return .number(Double(value.string.utf16.count))
            }
            if case .object(let object) = value { return object[name] ?? .null }
            if optional { return .null }
            throw SourceScriptError.unsupported("属性 \(name)")
        case .index(let base, let index):
            let value = try evaluate(base), item = try evaluate(index)
            if value == .null { return .null }
            if case .object(let object) = value { return object[item.string] ?? .null }
            let number = try integer(item)
            if case .array(let values) = value { return values.indices.contains(number) ? values[number] : .null }
            let text = value.string as NSString
            return number >= 0 && number < text.length ? .text(text.substring(with: NSRange(location: number, length: 1))) : .null
        case .call(let callee, let arguments):
            if case .variable(let name) = callee {
                let values = try arguments.map(evaluate)
                return try global(name, values)
            }
            if case .member(let base, let name, let optional) = callee {
                if case .variable(let namespace) = base, ["java", "cache", "Math", "JSON", "Object", "Date"].contains(namespace) {
                    let values = try arguments.map(evaluate)
                    return try native(namespace, name, values)
                }
                let receiver = try evaluate(base)
                if receiver == .null && optional { return .null }
                let values = try arguments.map(evaluate)
                return try method(receiver, name, values)
            }
            throw SourceScriptError.unsupported("动态函数调用")
        }
    }
    private func concatenate(_ lhs: String, _ rhs: String) throws -> SourceExpressionValue {
        guard lhs.utf16.count + rhs.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
        return .text(lhs + rhs)
    }
    private func integer(_ value: SourceExpressionValue) throws -> Int {
        let number = value.numeric
        guard number.isFinite, abs(number) < 10_000_000 else { throw SourceScriptError.budgetExceeded }
        return Int(number)
    }
    private func global(_ name: String, _ args: [SourceExpressionValue]) throws -> SourceExpressionValue {
        let value = args.first ?? .null
        switch name {
        case "String": return try bounded(value.string)
        case "Number": return .number(value.numeric)
        case "Boolean": return .bool(value.truthy)
        case "isNaN": return .bool(value.numeric.isNaN)
        case "isFinite": return .bool(value.numeric.isFinite)
        case "parseFloat":
            let trimmed = value.string.trimmingCharacters(in: .whitespacesAndNewlines)
            var prefix = ""
            var seenDot = false
            for char in trimmed {
                try tick()
                if prefix.isEmpty && (char == "-" || char == "+") { prefix.append(char) }
                else if char.isNumber { prefix.append(char) }
                else if char == "." && !seenDot { seenDot = true; prefix.append(char) }
                else { break }
            }
            return .number(Double(prefix) ?? .nan)
        case "parseInt":
            let radix = args.count > 1 ? try integer(args[1]) : 10
            guard (2...36).contains(radix) else { return .number(.nan) }
            var prefix = ""
            for char in value.string.trimmingCharacters(in: .whitespacesAndNewlines) {
                try tick()
                if prefix.isEmpty && (char == "-" || char == "+") { prefix.append(char) }
                else if Int(String(char), radix: radix) != nil { prefix.append(char) }
                else { break }
            }
            return .number(Int(prefix, radix: radix).map { Double($0) } ?? .nan)
        case "encodeURIComponent":
            guard value.string.utf8.count <= Self.maximumStringLength / 3 else { throw SourceScriptError.budgetExceeded }
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-_.!~*'()")
            return try bounded(value.string.addingPercentEncoding(withAllowedCharacters: allowed) ?? value.string)
        case "decodeURIComponent", "decodeURI":
            return try bounded(value.string.removingPercentEncoding ?? value.string)
        case "encodeURI":
            guard value.string.utf8.count <= Self.maximumStringLength / 3 else { throw SourceScriptError.budgetExceeded }
            return try bounded(value.string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value.string)
        case "btoa":
            guard value.string.utf8.count <= Self.maximumStringLength / 2 else { throw SourceScriptError.budgetExceeded }
            return try bounded(Data(value.string.utf8).base64EncodedString())
        case "atob":
            return try bounded(Self.decodeBase64UTF8(value.string))
        default: throw SourceScriptError.unsupported("函数 \(name)")
        }
    }

    private static func decodeBase64UTF8(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = cleaned.count % 4
        if remainder > 0 { cleaned += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: cleaned).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    private func native(_ namespace: String, _ name: String, _ args: [SourceExpressionValue]) throws -> SourceExpressionValue {
        let value = args.first ?? .null
        if namespace == "java" || namespace == "cache" {
            switch name {
            case "put":
                guard args.count == 2, value.string.utf8.count <= 256,
                      args[1].string.utf8.count <= 65_536,
                      storedVariables.count < 128 || storedVariables[value.string] != nil else { throw SourceScriptError.budgetExceeded }
                let total = storedVariables.reduce(0) { $0 + $1.value.utf8.count } - (storedVariables[value.string]?.utf8.count ?? 0) + args[1].string.utf8.count
                guard total <= 262_144 else { throw SourceScriptError.budgetExceeded }
                storedVariables[value.string] = args[1].string; return args[1]
            case "get": return .text(storedVariables[value.string] ?? "")
            case "encodeURI":
                if args.count > 1 && args[1].string.lowercased().contains("gb") {
                    let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632))
                    guard let data = value.string.data(using: String.Encoding(rawValue: encoding)), data.count <= Self.maximumStringLength / 3 else { throw SourceScriptError.budgetExceeded }
                    let hex = Array("0123456789ABCDEF")
                    var result = ""
                    result.reserveCapacity(data.count * 3)
                    for (index, byte) in data.enumerated() {
                        if index % 1024 == 0 { try tick() }
                        result.append("%"); result.append(hex[Int(byte >> 4)]); result.append(hex[Int(byte & 15)])
                    }
                    return try bounded(result)
                }
                guard value.string.utf8.count <= Self.maximumStringLength / 3 else { throw SourceScriptError.budgetExceeded }
                return try bounded(value.string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value.string)
            case "base64Encode":
                guard value.string.utf8.count <= Self.maximumStringLength / 2 else { throw SourceScriptError.budgetExceeded }
                return try bounded(Data(value.string.utf8).base64EncodedString())
            case "base64Decode":
                return try bounded(Self.decodeBase64UTF8(value.string))
            case "hexEncodeToString":
                guard value.string.utf8.count <= Self.maximumStringLength / 2 else { throw SourceScriptError.budgetExceeded }
                let encoded = Data(value.string.utf8).map { String(format: "%02x", $0) }.joined()
                return try bounded(encoded)
            case "hexDecodeToString":
                let clean = value.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard clean.count % 2 == 0, clean.count <= Self.maximumStringLength else { return .text("") }
                var bytes = Data()
                bytes.reserveCapacity(clean.count / 2)
                var idx = clean.startIndex
                var steps = 0
                while idx < clean.endIndex {
                    steps += 1
                    if steps % 512 == 0 { try tick() }
                    let next = clean.index(idx, offsetBy: 2)
                    guard let byte = UInt8(clean[idx..<next], radix: 16) else { return .text("") }
                    bytes.append(byte)
                    idx = next
                }
                return try bounded(String(data: bytes, encoding: .utf8) ?? "")
            case "md5Encode", "md5Encode16":
                let hash = Insecure.MD5.hash(data: Data(value.string.utf8)).map { String(format: "%02x", $0) }.joined()
                return .text(name == "md5Encode16" ? String(hash.dropFirst(8).prefix(16)) : hash)
            case "sha256":
                let hash = SHA256.hash(data: Data(value.string.utf8)).map { String(format: "%02x", $0) }.joined()
                return .text(hash)
            case "t2s", "s2t":
                guard value.string.utf16.count <= 65_536 else { throw SourceScriptError.budgetExceeded }
                let transform = name == "t2s" ? "Traditional-Simplified" : "Simplified-Traditional"
                return try bounded(value.string.applyingTransform(StringTransform(transform), reverse: false) ?? value.string)
            case "toNumChapter":
                guard value.string.utf16.count <= 65_536 else { throw SourceScriptError.budgetExceeded }
                return try bounded(Self.convertChineseChapterNumber(value.string))
            case "timeFormat":
                let ms = value.numeric
                guard ms.isFinite else { return .text("") }
                let date = Date(timeIntervalSince1970: ms > 10_000_000_000 ? ms / 1000.0 : ms)
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                return .text(formatter.string(from: date))
            case "log":
                return value
            default: throw SourceScriptError.unsupported("桥接 \(namespace).\(name)")
            }
        }
        if namespace == "Date" {
            if name == "now" {
                return .number(floor(Date().timeIntervalSince1970 * 1000))
            }
            throw SourceScriptError.unsupported("Date.\(name)")
        }
        if namespace == "Object" {
            guard case .object(let dict) = value else { return .array([]) }
            let sortedKeys = dict.keys.sorted()
            switch name {
            case "keys": return .array(sortedKeys.map { .text($0) })
            case "values": return .array(sortedKeys.compactMap { dict[$0] })
            case "entries": return .array(sortedKeys.compactMap { k in dict[k].map { .array([.text(k), $0]) } })
            default: throw SourceScriptError.unsupported("Object.\(name)")
            }
        }
        if namespace == "Math" {
            switch name {
            case "floor": return .number(floor(value.numeric))
            case "ceil": return .number(ceil(value.numeric))
            case "round": return .number(value.numeric.rounded())
            case "trunc": return .number(trunc(value.numeric))
            case "abs": return .number(abs(value.numeric))
            case "min": return .number(args.map(\.numeric).min() ?? .nan)
            case "max": return .number(args.map(\.numeric).max() ?? .nan)
            case "pow":
                let exp = args.count > 1 ? args[1].numeric : .nan
                return .number(pow(value.numeric, exp))
            case "random": return .number(Double.random(in: 0..<1))
            default: throw SourceScriptError.unsupported("Math.\(name)")
            }
        }
        if namespace == "JSON" {
            if name == "parse" {
                guard value.string.utf8.count <= 262_144, let data = value.string.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { throw SourceScriptError.unsupported("JSON 数据") }
                return try fromJSON(object, depth: 0)
            }
            if name == "stringify" {
                _ = try estimatedUTF16Budget(of: value)
                let object = try toJSON(value, depth: 0)
                guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .sortedKeys]),
                      let string = String(data: data, encoding: .utf8) else { throw SourceScriptError.unsupported("JSON 数据") }
                return try bounded(string)
            }
        }
        throw SourceScriptError.unsupported("内置函数 \(namespace).\(name)")
    }
    private func method(_ value: SourceExpressionValue, _ name: String, _ args: [SourceExpressionValue]) throws -> SourceExpressionValue {
        let first = args.first ?? .null

        // RegExp methods
        if case .regex(let pattern, let flags) = value {
            if name == "test" {
                let matches = try boundedMatches(first.string, pattern: pattern, flags: flags, all: false)
                return .bool(!matches.isEmpty)
            }
            throw SourceScriptError.unsupported("方法 \(name)")
        }

        // Array-native methods
        if case .array(let values) = value {
            switch name {
            case "join":
                let separator = args.isEmpty ? "," : try boundedString(first)
                var totalLength = 0
                var pieces: [String] = []
                pieces.reserveCapacity(values.count)
                for (idx, item) in values.enumerated() {
                    if idx > 0 { totalLength += separator.utf16.count }
                    let piece = try boundedString(item)
                    totalLength += piece.utf16.count
                    guard totalLength <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                    pieces.append(piece)
                }
                return .text(pieces.joined(separator: separator))
            case "slice":
                let count = values.count
                var start = args.isEmpty ? 0 : try integer(first)
                var end = args.count > 1 ? try integer(args[1]) : count
                if start < 0 { start += count }
                if end < 0 { end += count }
                start = min(count, max(0, start))
                end = min(count, max(0, end))
                return .array(end <= start ? [] : Array(values[start..<end]))
            case "includes":
                return .bool(values.contains { $0 == first || $0.string == first.string })
            case "indexOf":
                if let idx = values.firstIndex(where: { $0 == first || $0.string == first.string }) {
                    return .number(Double(idx))
                }
                return .number(-1)
            case "lastIndexOf":
                if let idx = values.lastIndex(where: { $0 == first || $0.string == first.string }) {
                    return .number(Double(idx))
                }
                return .number(-1)
            case "reverse":
                return .array(values.reversed())
            case "concat":
                var combined = values
                var budget = try estimatedUTF16Budget(of: .array(values))
                for arg in args {
                    if case .array(let other) = arg {
                        budget += try estimatedUTF16Budget(of: .array(other), limit: Self.maximumStringLength - budget)
                        combined.append(contentsOf: other)
                    } else {
                        budget += try estimatedUTF16Budget(of: arg, limit: Self.maximumStringLength - budget)
                        combined.append(arg)
                    }
                    guard combined.count <= 4096, budget <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                }
                return .array(combined)
            case "flat":
                var flattened: [SourceExpressionValue] = []
                var budget = 0
                for item in values {
                    if case .array(let nested) = item {
                        budget += try estimatedUTF16Budget(of: .array(nested), limit: Self.maximumStringLength - budget)
                        flattened.append(contentsOf: nested)
                    } else {
                        budget += try estimatedUTF16Budget(of: item, limit: Self.maximumStringLength - budget)
                        flattened.append(item)
                    }
                    guard flattened.count <= 4096, budget <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                }
                return .array(flattened)
            case "toString":
                return .text(try boundedString(value))
            default:
                break
            }
        }

        let text = try boundedString(value)
        switch name {
        case "trim": return try bounded(text.trimmingCharacters(in: .whitespacesAndNewlines))
        case "trimStart":
            return try bounded(String(text.drop { $0.isWhitespace || $0.isNewline }))
        case "trimEnd":
            return try bounded(String(text.reversed().drop { $0.isWhitespace || $0.isNewline }.reversed()))
        case "toLowerCase": return try bounded(text.lowercased())
        case "toUpperCase": return try bounded(text.uppercased())
        case "toString": return try bounded(text)
        case "startsWith": return .bool(text.hasPrefix(first.string))
        case "endsWith": return .bool(text.hasSuffix(first.string))
        case "includes": return .bool(text.contains(first.string))
        case "indexOf":
            let range = (text as NSString).range(of: first.string)
            return .number(Double(range.location == NSNotFound ? -1 : range.location))
        case "lastIndexOf":
            let range = (text as NSString).range(of: first.string, options: .backwards)
            return .number(Double(range.location == NSNotFound ? -1 : range.location))
        case "charCodeAt":
            let string = text as NSString
            let idx = args.isEmpty ? 0 : try integer(first)
            guard idx >= 0, idx < string.length else { return .number(.nan) }
            return .number(Double(string.character(at: idx)))
        case "concat":
            var out = text
            for arg in args {
                let s = arg.string
                guard out.utf16.count + s.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                out += s
            }
            return .text(out)
        case "repeat":
            let count = try integer(first)
            guard count >= 0, count <= 4096 else { throw SourceScriptError.budgetExceeded }
            guard text.utf16.count * count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
            return .text(String(repeating: text, count: count))
        case "padStart", "padEnd":
            let targetLen = try integer(first)
            guard targetLen >= 0, targetLen <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
            let pad = args.count > 1 ? try boundedString(args[1]) : " "
            guard !pad.isEmpty, text.count < targetLen else { return .text(text) }
            let needed = targetLen - text.count
            guard text.utf16.count + needed <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
            var padding = ""
            while padding.count < needed {
                try tick()
                guard text.utf16.count + padding.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                padding += pad
            }
            let prefix = String(padding.prefix(needed))
            guard text.utf16.count + prefix.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
            return .text(name == "padStart" ? prefix + text : text + prefix)
        case "substr":
            let string = text as NSString, length = string.length
            var start = args.isEmpty ? 0 : try integer(first)
            if start < 0 { start = max(0, length + start) }
            if start >= length { return .text("") }
            let len = args.count > 1 ? max(0, try integer(args[1])) : (length - start)
            let clamped = min(len, length - start)
            return .text(string.substring(with: NSRange(location: start, length: clamped)))
        case "substring", "slice", "charAt":
            let string = text as NSString, length = string.length
            var start = args.isEmpty ? 0 : try integer(first)
            var end = args.count > 1 ? try integer(args[1]) : length
            if name == "slice" { start = start < 0 ? length + start : start; end = end < 0 ? length + end : end }
            start = min(length, max(0, start)); end = min(length, max(0, end))
            if name == "charAt" { end = min(length, start + 1) }
            if name == "substring" && end < start { swap(&start, &end) }
            return .text(end < start ? "" : string.substring(with: NSRange(location: start, length: end - start)))
        case "split":
            if case .regex(let pattern, let flags) = first {
                let matches = try boundedMatches(text, pattern: pattern, flags: flags, all: true)
                let ns = text as NSString
                var parts: [SourceExpressionValue] = []
                var cursor = 0
                for m in matches {
                    if m.range.location >= cursor {
                        parts.append(.text(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))))
                        cursor = m.range.location + m.range.length
                        guard parts.count < 4096 else { throw SourceScriptError.budgetExceeded }
                    }
                }
                parts.append(.text(ns.substring(from: min(cursor, ns.length))))
                return .array(parts)
            }
            guard !first.string.isEmpty else { throw SourceScriptError.unsupported("空分隔符 split") }
            let parts = text.components(separatedBy: first.string)
            guard parts.count <= 4096 else { throw SourceScriptError.budgetExceeded }
            return .array(parts.map { .text($0) })
        case "join":
            throw SourceScriptError.unsupported("join 对象")
        case "search":
            if case .regex(let pattern, let flags) = first {
                let matches = try boundedMatches(text, pattern: pattern, flags: flags, all: false)
                return .number(Double(matches.first?.range.location ?? -1))
            }
            let range = (text as NSString).range(of: first.string)
            return .number(Double(range.location == NSNotFound ? -1 : range.location))
        case "replace", "replaceAll":
            guard args.count == 2 else { throw SourceScriptError.unsupported("replace 参数") }
            if case .regex(let pattern, let flags) = first { return try regexReplace(text, pattern: pattern, flags: flags, replacement: args[1].string, all: name == "replaceAll") }
            guard !first.string.isEmpty else { throw SourceScriptError.unsupported("空匹配替换") }
            if name == "replaceAll" {
                let maximumReplacements = text.utf16.count / max(1, first.string.utf16.count)
                guard text.utf16.count + maximumReplacements * args[1].string.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                return try bounded(text.replacingOccurrences(of: first.string, with: args[1].string))
            }
            if let range = text.range(of: first.string) {
                guard text.utf16.count + args[1].string.utf16.count <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
                return .text(text.replacingCharacters(in: range, with: args[1].string))
            }
            return value
        case "match":
            guard case .regex(let pattern, let flags) = first else { throw SourceScriptError.unsupported("match 仅支持正则字面量") }
            let matches = try boundedMatches(text, pattern: pattern, flags: flags, all: flags.contains("g"))
            guard let result = matches.first else { return .null }
            let string = text as NSString
            if flags.contains("g") { return .array(matches.map { .text(string.substring(with: $0.range)) }) }
            return .array((0..<result.numberOfRanges).map { index in
                let range = result.range(at: index)
                return range.location == NSNotFound ? .null : .text(string.substring(with: range))
            })
        default: throw SourceScriptError.unsupported("方法 \(name)")
        }
    }
    private static func hasUnsafeBraceQuantifier(_ pattern: String) -> Bool {
        guard pattern.contains("{") || pattern.contains("}") else { return false }
        let chars = Array(pattern)
        var inCharClass = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "\\" {
                // Skip escaped literal characters such as `\{` or `\}`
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
            if c == "{" {
                var closeIdx: Int? = nil
                var j = i + 1
                while j < chars.count {
                    if chars[j] == "\\" { j += 2; continue }
                    if chars[j] == "}" { closeIdx = j; break }
                    j += 1
                }
                guard let end = closeIdx else { return true }
                let body = String(chars[(i + 1)..<end])
                let parts = body.split(separator: ",", omittingEmptySubsequences: false)
                guard (1...2).contains(parts.count) else { return true }
                for part in parts where !part.isEmpty {
                    guard let val = Int(part), (0...64).contains(val) else { return true }
                }
                i = end + 1
                continue
            }
            i += 1
        }
        return false
    }

    private static func convertChineseChapterNumber(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "第([零〇一二两三四五六七八九十百千万]+)([章节回卷集部篇])") else {
            return input
        }
        let nsRange = NSRange(input.startIndex..., in: input)
        guard let match = regex.firstMatch(in: input, range: nsRange),
              let fullRange = Range(match.range(at: 0), in: input),
              let numRange = Range(match.range(at: 1), in: input),
              let unitRange = Range(match.range(at: 2), in: input),
              let number = parseChineseNumeral(String(input[numRange])) else {
            return input
        }
        var output = input
        output.replaceSubrange(fullRange, with: "第\(number)\(input[unitRange])")
        return output
    }

    private static func parseChineseNumeral(_ text: String) -> Int? {
        let digits: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
            "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
        ]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000, "万": 10000]
        if text.allSatisfy({ digits[$0] != nil }) {
            var direct = 0
            for ch in text {
                let (mul, o1) = direct.multipliedReportingOverflow(by: 10)
                if o1 { return nil }
                let (sum, o2) = mul.addingReportingOverflow(digits[ch] ?? 0)
                if o2 { return nil }
                direct = sum
            }
            return direct
        }
        var total = 0
        var section = 0
        var current = 0
        for ch in text {
            if let d = digits[ch] {
                current = d
            } else if let u = units[ch] {
                if u == 10000 {
                    let (secSum, o1) = section.addingReportingOverflow(current)
                    if o1 { return nil }
                    let (secMul, o2) = secSum.multipliedReportingOverflow(by: u)
                    if o2 { return nil }
                    let (totSum, o3) = total.addingReportingOverflow(secMul)
                    if o3 { return nil }
                    total = totSum
                    section = 0
                } else {
                    let mult = (current == 0 && u == 10) ? 1 : current
                    let (term, o1) = mult.multipliedReportingOverflow(by: u)
                    if o1 { return nil }
                    let (secSum, o2) = section.addingReportingOverflow(term)
                    if o2 { return nil }
                    section = secSum
                }
                current = 0
            } else {
                return nil
            }
        }
        let (s1, o1) = total.addingReportingOverflow(section)
        if o1 { return nil }
        let (result, o2) = s1.addingReportingOverflow(current)
        if o2 { return nil }
        return result > 0 ? result : nil
    }

    private func boundedMatches(_ text: String, pattern: String, flags: String, all: Bool) throws -> [NSTextCheckingResult] {
        guard pattern.utf8.count <= 2048, !Self.hasUnsafeBraceQuantifier(pattern), pattern.filter({ $0 == "(" }).count <= 32 else {
            throw SourceScriptError.unsupported("正则复杂度或计数重复")
        }
        var options: NSRegularExpression.Options = []
        if flags.contains("i") { options.insert(.caseInsensitive) }
        if flags.contains("m") { options.insert(.anchorsMatchLines) }
        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { throw SourceScriptError.unsupported("正则表达式") }
        var matches: [NSTextCheckingResult] = []
        var failure: Error?
        // Public Foundation progress callbacks can interrupt a long-running ICU match.
        expression.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(location: 0, length: text.utf16.count)) { result, _, stop in
            do { try self.tick() } catch { failure = error; stop.pointee = true; return }
            if let result {
                if matches.count >= 4096 { failure = SourceScriptError.budgetExceeded; stop.pointee = true; return }
                matches.append(result)
                if !all { stop.pointee = true }
            }
        }
        if let failure { throw failure }
        try tick()
        return matches
    }
    func replaceFirstMatchOnly(_ text: String, pattern: String, replacement: String) throws -> String {
        let matches = try boundedMatches(text, pattern: pattern, flags: "", all: false)
        guard let match = matches.first else { return "" }
        try tick()
        let referenceCount = replacement.filter { $0 == "$" }.count
        let longestCapture = (0..<match.numberOfRanges).map { match.range(at: $0).length }.max() ?? 0
        let (captureExpansion, overflow) = referenceCount.multipliedReportingOverflow(by: longestCapture)
        guard !overflow,
              captureExpansion <= Self.maximumStringLength,
              replacement.utf16.count <= Self.maximumStringLength - captureExpansion else {
            throw SourceScriptError.budgetExceeded
        }
        let expression = try NSRegularExpression(pattern: pattern)
        let output = expression.replacementString(for: match, in: text, offset: 0, template: replacement)
        return try bounded(output).string
    }

    private func regexReplace(_ text: String, pattern: String, flags: String, replacement: String, all: Bool) throws -> SourceExpressionValue {
        let matches = try boundedMatches(text, pattern: pattern, flags: flags, all: all || flags.contains("g"))
        guard !matches.isEmpty else { return .text(text) }
        let referenceCount = replacement.filter { $0 == "$" }.count
        var estimatedLength = text.utf16.count
        for match in matches {
            try tick()
            let longestCapture = (0..<match.numberOfRanges).map { match.range(at: $0).length }.max() ?? 0
            estimatedLength += replacement.utf16.count + referenceCount * longestCapture - match.range.length
            guard estimatedLength <= Self.maximumStringLength else { throw SourceScriptError.budgetExceeded }
        }
        var options: NSRegularExpression.Options = []
        if flags.contains("i") { options.insert(.caseInsensitive) }
        if flags.contains("m") { options.insert(.anchorsMatchLines) }
        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
        let expression = try NSRegularExpression(pattern: pattern, options: options)
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            try tick()
            let output = expression.replacementString(for: match, in: text, offset: 0, template: replacement)
            guard match.range.location >= 0,
                  match.range.location + match.range.length <= mutable.length,
                  mutable.length - match.range.length + output.utf16.count <= Self.maximumStringLength else {
                throw SourceScriptError.budgetExceeded
            }
            mutable.replaceCharacters(in: match.range, with: output)
        }
        return try bounded(mutable as String)
    }
    private func fromJSON(_ object: Any, depth: Int) throws -> SourceExpressionValue {
        try tick(); guard depth < 24 else { throw SourceScriptError.budgetExceeded }
        if let value = object as? String { return try bounded(value) }
        if let value = object as? NSNumber { return CFGetTypeID(value) == CFBooleanGetTypeID() ? .bool(value.boolValue) : .number(value.doubleValue) }
        if let values = object as? [Any] { guard values.count <= 4096 else { throw SourceScriptError.budgetExceeded }; return .array(try values.map { try fromJSON($0, depth: depth + 1) }) }
        if let values = object as? [String: Any] { guard values.count <= 256 else { throw SourceScriptError.budgetExceeded }; return .object(try values.mapValues { try fromJSON($0, depth: depth + 1) }) }
        return .null
    }
    private func toJSON(_ value: SourceExpressionValue, depth: Int) throws -> Any {
        try tick(); guard depth < 24 else { throw SourceScriptError.budgetExceeded }
        switch value {
        case .text(let value): return value
        case .number(let value): guard value.isFinite else { return NSNull() }; return value
        case .bool(let value): return value
        case .array(let values): return try values.map { try toJSON($0, depth: depth + 1) }
        case .object(let values): return try values.mapValues { try toJSON($0, depth: depth + 1) }
        default: return NSNull()
        }
    }
}
