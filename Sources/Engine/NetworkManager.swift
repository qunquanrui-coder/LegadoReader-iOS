import Foundation
import CoreFoundation

public class NetworkManager {
    public static let shared = NetworkManager()
    private let session: URLSession
    
    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "zh-CN,zh-Hans;q=0.9"
        ]
        self.session = URLSession(configuration: config)
    }
    
    private func sanitizeUrlString(_ raw: String) -> String {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let commaRange = clean.range(of: ",{") {
            clean = String(clean[..<commaRange.lowerBound])
        }
        if let hashRange = clean.range(of: "#") {
            clean = String(clean[..<hashRange.lowerBound])
        }
        return clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    public func fetchString(from urlString: String, referer: String? = nil, headerJSON: String? = nil) async throws -> (String, URL) {
        let cleanUrlStr = sanitizeUrlString(urlString)
        guard let url = URL(string: cleanUrlStr) ?? Self.encodePreservingEscapes(cleanUrlStr).flatMap({ URL(string: $0) }) else {
            throw URLError(.badURL)
        }
        
        var request = URLRequest(url: url)
        if let referer = referer, !referer.isEmpty {
            let cleanReferer = sanitizeUrlString(referer)
            if !cleanReferer.isEmpty && !Self.containsControlHeaderCharacters(cleanReferer) {
                request.setValue(cleanReferer, forHTTPHeaderField: "Referer")
            }
        }
        Self.applyCustomHeaders(from: headerJSON, to: &request)
        
        let (data, response) = try await session.data(for: request)
        if let response = response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
            throw URLError(.badServerResponse)
        }
        let finalUrl = response.url ?? url
        return (try decodeData(data, response: response), finalUrl)
    }
    
    public func executeSearch(source: BookSource, keyword: String) async throws -> (String, URL) {
        try await LegadoJSEngine.shared.withSession(source: source) {
            try await executeSearchInSession(source: source, keyword: keyword)
        }
    }

    private func executeSearchInSession(source: BookSource, keyword: String) async throws -> (String, URL) {
        guard let rawSearchUrl = source.searchUrl, !rawSearchUrl.isEmpty else {
            throw URLError(.badURL)
        }
        
        // Check if GBK encoding is requested in searchUrl
        let isGBK = rawSearchUrl.lowercased().contains("gbk") || rawSearchUrl.lowercased().contains("gb2312")
        let encodedKey = encodeKeyword(keyword, useGBK: isGBK)
        let cleanBaseUrl = sanitizeUrlString(source.bookSourceUrl)
        
        let replaced: String
        if rawSearchUrl.lowercased().contains("@js:") || rawSearchUrl.lowercased().contains("<js>") || rawSearchUrl.contains("java.") || LegadoJSEngine.shared.hasInlineExpressions(rawSearchUrl) {
            replaced = LegadoJSEngine.shared.renderUrlTemplate(
                rawSearchUrl,
                baseUrl: cleanBaseUrl,
                key: keyword,
                page: 1,
                encodedKeyOverride: encodedKey
            )
        } else {
            replaced = rawSearchUrl
                .replacingOccurrences(of: "{{key}}", with: encodedKey)
                .replacingOccurrences(of: "{key}", with: encodedKey)
                .replacingOccurrences(of: "{{page}}", with: "1")
                .replacingOccurrences(of: "{page}", with: "1")
        }
        
        try LegadoJSEngine.shared.throwIfSessionFailed()
        try Task.checkCancellation()
        var urlPart = replaced
        var method = "GET"
        var bodyStr: String?
        
        if let commaRange = replaced.range(of: ",{") {
            urlPart = String(replaced[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let optPart = "{" + String(replaced[commaRange.upperBound...])
            
            if optPart.lowercased().contains("'post'") || optPart.lowercased().contains("\"post\"") {
                method = "POST"
            }
            
            // Extract body from either JSON or single-quoted dict {'body':'...'}
            if let bodyMatch = extractOptionValue(from: optPart, key: "body") {
                bodyStr = bodyMatch
            }
        }
        
        let fullUrlStr: String
        if urlPart.lowercased().hasPrefix("http") {
            fullUrlStr = urlPart
        } else if let base = URL(string: cleanBaseUrl),
                  let resolved = URL(string: urlPart, relativeTo: base)?.absoluteString {
            fullUrlStr = resolved
        } else {
            fullUrlStr = cleanBaseUrl + (urlPart.hasPrefix("/") ? "" : "/") + urlPart
        }
        
        guard let url = URL(string: fullUrlStr) else {
            throw URLError(.badURL)
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(cleanBaseUrl, forHTTPHeaderField: "Referer")
        Self.applyCustomHeaders(from: source.header, to: &request)
        
        if method == "POST", let bodyStr = bodyStr {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyStr.data(using: .utf8)
        }
        
        let (data, response) = try await session.data(for: request)
        try Self.validateSearchResponse(response)
        let finalUrl = response.url ?? url
        return (try decodeData(data, response: response), finalUrl)
    }
    
    private static func containsControlHeaderCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0 == "\u{0}" }
    }

    private static func normalizeSingleQuotedJSON(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        var inSingle = false
        var inDouble = false
        var escaped = false
        for ch in raw {
            if escaped {
                if inSingle && ch == "'" {
                    out.append("'")
                } else {
                    out.append("\\")
                    out.append(ch)
                }
                escaped = false
                continue
            }
            if ch == "\\" {
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                out.append("\"")
                continue
            }
            if ch == "\"" {
                if inSingle {
                    out.append("\\\"")
                } else {
                    inDouble.toggle()
                    out.append("\"")
                }
                continue
            }
            out.append(ch)
        }
        if escaped { out.append("\\") }
        return out
    }

    static func applyCustomHeaders(from headerJSON: String?, to request: inout URLRequest) {
        guard let raw = headerJSON?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return
        }
        let dict: [String: Any]?
        if let data = raw.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = parsed
        } else if let normalizedData = normalizeSingleQuotedJSON(raw).data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: normalizedData) as? [String: Any] {
            dict = parsed
        } else {
            dict = nil
        }
        guard let dict else { return }
        let allowedKeys: Set<String> = [
            "user-agent", "accept", "accept-language", "x-requested-with",
            "referer", "cookie", "origin"
        ]
        for (key, value) in dict {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerKey = cleanKey.lowercased()
            guard allowedKeys.contains(lowerKey),
                  let strVal = value as? String else {
                continue
            }
            let cleanVal = strVal.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanVal.isEmpty, !containsControlHeaderCharacters(cleanVal) else {
                continue
            }
            if lowerKey == "cookie" {
                request.httpShouldHandleCookies = false
            }
            request.setValue(cleanVal, forHTTPHeaderField: cleanKey)
        }
    }

    static func validateSearchResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private func extractOptionValue(from optString: String, key: String) -> String? {
        // Try standard JSON first
        let normalized = optString.replacingOccurrences(of: "'", with: "\"")
        if let data = normalized.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let val = dict[key] as? String {
            return val
        }
        // Regex fallback for 'body': '...'
        let pattern = "['\"]\(key)['\"]\\s*:\\s*['\"]([^'\"]+)['\"]"
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           let match = regex.firstMatch(in: optString, range: NSRange(optString.startIndex..., in: optString)),
           let range = Range(match.range(at: 1), in: optString) {
            return String(optString[range])
        }
        return nil
    }
    
    private static let queryValueAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    /// Percent-encodes only unescaped spaces / non-ASCII characters without double-encoding existing `%XX` sequences.
    private static func encodePreservingEscapes(_ raw: String) -> String? {
        var result = ""
        result.reserveCapacity(raw.count)
        let chars = Array(raw)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "%", i + 2 < chars.count, chars[i + 1].isHexDigit, chars[i + 2].isHexDigit {
                result.append(ch)
                result.append(chars[i + 1])
                result.append(chars[i + 2])
                i += 3
            } else if String(ch).rangeOfCharacter(from: CharacterSet.urlFragmentAllowed.inverted) == nil {
                result.append(ch)
                i += 1
            } else if let encoded = String(ch).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
                result.append(encoded)
                i += 1
            } else {
                return nil
            }
        }
        return result
    }

    private func encodeKeyword(_ keyword: String, useGBK: Bool) -> String {
        if useGBK {
            let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(0x0632)) // GB18030
            if let data = keyword.data(using: String.Encoding(rawValue: nsEnc)) {
                return data.map { String(format: "%%%02X", $0) }.joined()
            }
        }
        return keyword.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed) ?? keyword
    }
    
    private func decodeData(_ data: Data, response: URLResponse? = nil) throws -> String {
        let declared = Self.declaredCharset(from: response, data: data)
        if let declared {
            if declared.contains("gb") {
                for cfEnc: UInt32 in [0x0632, 0x0631, 0x0630] {
                    let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc))
                    if let text = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                        return text
                    }
                }
            } else if declared.contains("utf-8") || declared == "utf8" {
                if let text = String(data: data, encoding: .utf8) {
                    return text
                }
                return String(decoding: data, as: UTF8.self)
            }
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        for cfEnc: UInt32 in [0x0632, 0x0631, 0x0630] {
            let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc))
            if let text = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                return text
            }
        }
        if let text = String(data: data, encoding: .isoLatin1) {
            return text
        }
        throw URLError(.cannotDecodeContentData)
    }

    private static func declaredCharset(from response: URLResponse?, data: Data) -> String? {
        if let name = response?.textEncodingName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty {
            return name
        }
        let prefix = data.prefix(2048)
        guard let ascii = String(data: prefix, encoding: .isoLatin1)?.lowercased() else { return nil }
        let pattern = #"charset\s*=\s*['"]?([a-z0-9\-_]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: ascii, range: NSRange(ascii.startIndex..., in: ascii)),
           let range = Range(match.range(at: 1), in: ascii) {
            return String(ascii[range])
        }
        return nil
    }
}
