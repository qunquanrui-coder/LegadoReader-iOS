import Foundation
import CoreFoundation
import Darwin

public enum NetworkSafetyError: LocalizedError, Equatable {
    case unsupportedScheme(String)
    case responseTooLarge(limitBytes: Int)
    case blockedHost(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedScheme(let scheme):
            return "安全拦截：不支持的网络协议（\(scheme.isEmpty ? "空协议" : scheme)），仅允许 http / https。"
        case .responseTooLarge(let limitBytes):
            let mb = Double(limitBytes) / (1024 * 1024)
            return String(format: "响应内容超过 %.1f MB 大小上限，已中断下载。", mb)
        case .blockedHost(let host):
            return "安全拦截：禁止访问本机回环或链路本地地址（\(host)）。"
        }
    }
}

private final class BoundedHTTPTransferDelegate: NSObject, URLSessionDataDelegate {
    private struct TransferState {
        let maxBytes: Int
        let disallowHTTPSDowngrade: Bool
        let startedWithHTTPS: Bool
        let initialRequestURL: URL?
        let cookieScopeBaseURL: String?
        var response: URLResponse?
        var data: Data
        var safetyError: Error?
        var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    }

    private let lock = NSLock()
    private var transfers: [Int: TransferState] = [:]

    func register(
        task: URLSessionDataTask,
        maxBytes: Int,
        disallowHTTPSDowngrade: Bool = false,
        startedWithHTTPS: Bool = false,
        initialRequestURL: URL? = nil,
        cookieScopeBaseURL: String? = nil,
        continuation: CheckedContinuation<(Data, URLResponse), Error>
    ) {
        lock.lock()
        transfers[task.taskIdentifier] = TransferState(
            maxBytes: maxBytes,
            disallowHTTPSDowngrade: disallowHTTPSDowngrade,
            startedWithHTTPS: startedWithHTTPS,
            initialRequestURL: initialRequestURL,
            cookieScopeBaseURL: cookieScopeBaseURL,
            response: nil,
            data: Data(),
            safetyError: nil,
            continuation: continuation
        )
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let nextURL = request.url else {
            recordSafetyError(NetworkSafetyError.unsupportedScheme(""), for: task.taskIdentifier)
            completionHandler(nil)
            task.cancel()
            return
        }
        do {
            try NetworkManager.validateHTTPURL(nextURL)
            lock.lock()
            let state = transfers[task.taskIdentifier]
            let shouldBlockDowngrade = (state?.disallowHTTPSDowngrade ?? false)
                && (state?.startedWithHTTPS ?? false)
                && nextURL.scheme?.lowercased() == "http"
            let originURL = state?.initialRequestURL ?? response.url
            let cookieScopeBase = state?.cookieScopeBaseURL ?? response.url?.absoluteString
            lock.unlock()
            if shouldBlockDowngrade {
                recordSafetyError(NetworkSafetyError.unsupportedScheme("http (https downgrade)"), for: task.taskIdentifier)
                completionHandler(nil)
                task.cancel()
                return
            }
            // Prevent 301/302/303 redirects from silently downgrading write/WebDAV HTTP methods into GET
            // (which could otherwise return a false 200 OK). Deliver the redirect response to the caller instead.
            if NetworkManager.shouldRefuseMethodDowngradeRedirect(
                originalMethod: task.originalRequest?.httpMethod,
                nextMethod: request.httpMethod
            ) {
                completionHandler(nil)
                return
            }
            var sanitizedRequest = request
            // Strictly strip Authorization on ANY cross-origin redirect (scheme, host, or port change).
            if !NetworkManager.isSameOrigin(nextURL, originURL) {
                sanitizedRequest.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            if let cookieScopeBase,
               !NetworkManager.isSameCookieDomain(requestURL: nextURL, sourceBaseURL: cookieScopeBase) {
                sanitizedRequest.setValue(nil, forHTTPHeaderField: "Cookie")
                sanitizedRequest.setValue(nil, forHTTPHeaderField: "Authorization")
                sanitizedRequest.httpShouldHandleCookies = false
            }
            completionHandler(sanitizedRequest)
        } catch {
            recordSafetyError(error, for: task.taskIdentifier)
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        lock.lock()
        guard var state = transfers[dataTask.taskIdentifier] else {
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        state.response = response
        if state.safetyError == nil && response.expectedContentLength > 0 && response.expectedContentLength > Int64(state.maxBytes) {
            state.safetyError = NetworkSafetyError.responseTooLarge(limitBytes: state.maxBytes)
            transfers[dataTask.taskIdentifier] = state
            lock.unlock()
            completionHandler(.cancel)
            return
        }
        transfers[dataTask.taskIdentifier] = state
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        var shouldCancel = false
        lock.lock()
        if var state = transfers[dataTask.taskIdentifier] {
            if state.safetyError == nil && state.data.count + data.count > state.maxBytes {
                state.safetyError = NetworkSafetyError.responseTooLarge(limitBytes: state.maxBytes)
                shouldCancel = true
            } else if state.safetyError == nil {
                state.data.append(data)
            }
            transfers[dataTask.taskIdentifier] = state
        }
        lock.unlock()
        if shouldCancel {
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let state = transfers.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let continuation = state?.continuation else { return }
        if let safetyError = state?.safetyError {
            continuation.resume(throwing: safetyError)
            return
        }
        if let error {
            continuation.resume(throwing: error)
            return
        }
        guard let response = state?.response ?? task.response else {
            continuation.resume(throwing: URLError(.badServerResponse))
            return
        }
        continuation.resume(returning: (state?.data ?? Data(), response))
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        lock.lock()
        let remaining = transfers
        transfers.removeAll()
        lock.unlock()
        let failure = error ?? URLError(.cancelled)
        for (_, state) in remaining {
            state.continuation?.resume(throwing: state.safetyError ?? failure)
        }
    }

    private func recordSafetyError(_ error: Error, for taskID: Int) {
        lock.lock()
        if var state = transfers[taskID], state.safetyError == nil {
            state.safetyError = error
            transfers[taskID] = state
        }
        lock.unlock()
    }
}

private final class CancellableDataTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var isCancelled = false

    func attachAndResume(_ task: URLSessionDataTask) {
        lock.lock()
        let alreadyCancelled = isCancelled
        self.task = task
        lock.unlock()
        if alreadyCancelled {
            task.cancel()
        } else {
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }
}

public class NetworkManager {
    public static let shared = NetworkManager()
    public static let webDAV: NetworkManager = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return NetworkManager(configuration: config, maxResponseBytes: 25 * 1024 * 1024)
    }()
    public static let defaultMaxResponseBytes = 10 * 1024 * 1024 // 10 MB

    private let session: URLSession
    private let transferDelegate: BoundedHTTPTransferDelegate
    private let maxResponseBytes: Int
    
    private convenience init() {
        // Use an ephemeral session so untrusted third-party book-source cookies stay isolated from
        // `HTTPCookieStorage.shared` and never persist to disk across app launches.
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 0)
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "zh-CN,zh-Hans;q=0.9"
        ]
        self.init(configuration: config, maxResponseBytes: Self.defaultMaxResponseBytes)
    }

    init(configuration: URLSessionConfiguration, maxResponseBytes: Int = NetworkManager.defaultMaxResponseBytes) {
        let delegate = BoundedHTTPTransferDelegate()
        self.transferDelegate = delegate
        self.maxResponseBytes = max(1024, maxResponseBytes)
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public static func validateHTTPURL(_ url: URL) throws {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else {
            throw NetworkSafetyError.unsupportedScheme(scheme)
        }
        guard let rawHost = url.host, !rawHost.isEmpty else {
            throw URLError(.badURL)
        }
        if isBlockedLoopbackOrMetadataHost(rawHost) {
            throw NetworkSafetyError.blockedHost(rawHost)
        }
    }

    /// Blocks loopback, unspecified, link-local, and cloud-metadata addresses (including numeric/octal/hex
    /// IPv4 and IPv4-mapped IPv6 encodings) while preserving RFC1918 LAN addresses & `.local` for NAS WebDAV.
    private static func isBlockedLoopbackOrMetadataHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if let zoneIdx = host.firstIndex(of: "%") {
            host = String(host[..<zoneIdx])
        }
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else { return true }
        if host == "localhost" || host.hasSuffix(".localhost")
            || host == "metadata.google.internal" || host == "metadata.goog" {
            return true
        }
        func isBlockedIPv4(_ addr: UInt32) -> Bool {
            let b0 = (addr >> 24) & 0xFF
            let b1 = (addr >> 16) & 0xFF
            let b2 = (addr >> 8) & 0xFF
            let b3 = addr & 0xFF
            if b0 == 0 || b0 == 127 { return true } // 0.0.0.0/8, 127.0.0.0/8
            if b0 == 169 && b1 == 254 { return true } // 169.254.0.0/16 (link-local & AWS/GCP/Azure metadata)
            if b0 == 100 && b1 == 100 && b2 == 100 && b3 == 200 { return true } // Alibaba Cloud metadata
            return false
        }
        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            return isBlockedIPv4(UInt32(bigEndian: addr4.s_addr))
        }
        // Catch obfuscated decimal/octal/hex IPv4 literals (e.g. 2130706433, 0177.0.0.1, 0x7f000001).
        if !host.contains(":"), inet_aton(host, &addr4) != 0 {
            return isBlockedIPv4(UInt32(bigEndian: addr4.s_addr))
        }
        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
            if bytes.count == 16 {
                let allZeroPrefix12 = bytes[0..<12].allSatisfy { $0 == 0 }
                let allZeroPrefix15 = bytes[0..<15].allSatisfy { $0 == 0 }
                if allZeroPrefix15 && (bytes[15] == 0 || bytes[15] == 1) { return true } // :: or ::1
                if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true } // fe80::/10 link-local
                let isIPv4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
                if isIPv4Mapped || (allZeroPrefix12 && !(bytes[12] == 0 && bytes[13] == 0 && bytes[14] == 0 && bytes[15] <= 1)) {
                    let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
                    return isBlockedIPv4(v4)
                }
            }
        }
        return false
    }

    internal static func shouldRefuseMethodDowngradeRedirect(originalMethod: String?, nextMethod: String?) -> Bool {
        let orig = (originalMethod ?? "GET").uppercased()
        let next = (nextMethod ?? "GET").uppercased()
        let nonDowngradableMethods: Set<String> = ["PUT", "MKCOL", "PROPFIND", "DELETE", "PATCH", "COPY", "MOVE"]
        return nonDowngradableMethods.contains(orig) && next != orig
    }

    public func performDataRequest(
        _ request: URLRequest,
        maxBytes: Int? = nil,
        disallowHTTPSDowngrade: Bool = false,
        cookieScopeBaseURL: String? = nil
    ) async throws -> (Data, URLResponse) {
        try await performBoundedRequest(
            request,
            maxBytesOverride: maxBytes,
            disallowHTTPSDowngrade: disallowHTTPSDowngrade,
            cookieScopeBaseURL: cookieScopeBaseURL
        )
    }

    private func performBoundedRequest(
        _ request: URLRequest,
        maxBytesOverride: Int? = nil,
        disallowHTTPSDowngrade: Bool = false,
        cookieScopeBaseURL: String? = nil
    ) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        try Self.validateHTTPURL(url)
        try Task.checkCancellation()
        let task = session.dataTask(with: request)
        let box = CancellableDataTaskBox()
        let effectiveMax = max(1024, maxBytesOverride ?? maxResponseBytes)
        let startedHTTPS = url.scheme?.lowercased() == "https"
        let effectiveCookieScope = cookieScopeBaseURL ?? url.absoluteString
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transferDelegate.register(
                    task: task,
                    maxBytes: effectiveMax,
                    disallowHTTPSDowngrade: disallowHTTPSDowngrade,
                    startedWithHTTPS: startedHTTPS,
                    initialRequestURL: url,
                    cookieScopeBaseURL: effectiveCookieScope,
                    continuation: continuation
                )
                box.attachAndResume(task)
            }
        } onCancel: {
            box.cancel()
        }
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
    
    public func fetchString(
        from urlString: String,
        referer: String? = nil,
        headerJSON: String? = nil,
        sourceBaseURL: String? = nil,
        maxBytes: Int? = nil,
        disallowHTTPSDowngrade: Bool = false
    ) async throws -> (String, URL) {
        let cleanUrlStr = sanitizeUrlString(urlString)
        guard let url = URL(string: cleanUrlStr) ?? Self.encodePreservingEscapes(cleanUrlStr).flatMap({ URL(string: $0) }) else {
            throw URLError(.badURL)
        }
        try Self.validateHTTPURL(url)
        
        var request = URLRequest(url: url)
        if let referer = referer, !referer.isEmpty {
            let cleanReferer = sanitizeUrlString(referer)
            if !cleanReferer.isEmpty && !Self.containsControlHeaderCharacters(cleanReferer) {
                request.setValue(cleanReferer, forHTTPHeaderField: "Referer")
            }
        }
        Self.applyCustomHeaders(from: headerJSON, to: &request, sourceBaseURL: sourceBaseURL ?? url.absoluteString)
        
        let (data, response) = try await performBoundedRequest(
            request,
            maxBytesOverride: maxBytes,
            disallowHTTPSDowngrade: disallowHTTPSDowngrade,
            cookieScopeBaseURL: sourceBaseURL ?? url.absoluteString
        )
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

    /// Executes a Legado explore category URL template, supporting `{{page}}`, `{page}`,
    /// inline JS templates, and `,{method:'POST', body:..., headers:...}` option objects.
    public func executeExplore(source: BookSource, urlTemplate: String, page: Int = 1) async throws -> (String, URL) {
        try await LegadoJSEngine.shared.withSession(source: source) {
            try await executeExploreInSession(source: source, urlTemplate: urlTemplate, page: max(1, page))
        }
    }

    internal func executeExploreInSession(source: BookSource, urlTemplate: String, page: Int) async throws -> (String, URL) {
        let trimmedTemplate = urlTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTemplate.isEmpty else {
            throw URLError(.badURL)
        }
        let cleanBaseUrl = sanitizeUrlString(source.bookSourceUrl)
        let pageString = String(max(1, page))
        let lowerRaw = trimmedTemplate.lowercased()
        let hasScriptTemplate = lowerRaw.contains("@js:")
            || lowerRaw.contains("<js>")
            || trimmedTemplate.contains("java.")
            || LegadoJSEngine.shared.hasInlineExpressions(trimmedTemplate)

        let replaced: String
        var rawOptionTemplate: String? = nil
        if hasScriptTemplate {
            replaced = LegadoJSEngine.shared.renderUrlTemplate(
                trimmedTemplate,
                baseUrl: cleanBaseUrl,
                key: "",
                page: max(1, page)
            )
            .replacingOccurrences(of: "{page}", with: pageString)
        } else {
            if let rawComma = trimmedTemplate.range(of: ",{") {
                rawOptionTemplate = "{" + String(trimmedTemplate[rawComma.upperBound...])
            }
            replaced = trimmedTemplate
                .replacingOccurrences(of: "{{page}}", with: pageString)
                .replacingOccurrences(of: "{page}", with: pageString)
        }

        try LegadoJSEngine.shared.throwIfSessionFailed()
        try Task.checkCancellation()

        var urlPart = replaced
        var method = "GET"
        var bodyStr: String?
        var bodyIsJSON = false
        var optionHeaderJSON: String? = nil

        if let commaRange = replaced.range(of: ",{") {
            urlPart = String(replaced[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let optPart = "{" + String(replaced[commaRange.upperBound...])
            let optDict = parseSearchOptions(from: optPart)
            if let m = (optDict?["method"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
               !m.isEmpty {
                method = m
            } else if optPart.lowercased().contains("'post'") || optPart.lowercased().contains("\"post\"") {
                method = "POST"
            }

            if let rawOpt = rawOptionTemplate,
               let rawDict = parseSearchOptions(from: rawOpt),
               let rawBody = rawDict["body"] {
                if let rawBodyStr = rawBody as? String,
                   Self.looksLikeJSONPayload(rawBodyStr.replacingOccurrences(of: "{{page}}", with: pageString).replacingOccurrences(of: "{page}", with: pageString)) {
                    bodyStr = rawBodyStr
                        .replacingOccurrences(of: "{{page}}", with: pageString)
                        .replacingOccurrences(of: "{page}", with: pageString)
                    bodyIsJSON = true
                } else if JSONSerialization.isValidJSONObject(rawBody),
                          let data = try? JSONSerialization.data(withJSONObject: rawBody),
                          let rawSerialized = String(data: data, encoding: .utf8) {
                    bodyStr = rawSerialized
                        .replacingOccurrences(of: "{{page}}", with: pageString)
                        .replacingOccurrences(of: "{page}", with: pageString)
                    bodyIsJSON = true
                }
            }

            if bodyStr == nil {
                if let bodyObj = optDict?["body"] {
                    if let str = bodyObj as? String {
                        bodyStr = str
                        bodyIsJSON = Self.looksLikeJSONPayload(str)
                    } else if JSONSerialization.isValidJSONObject(bodyObj),
                              let data = try? JSONSerialization.data(withJSONObject: bodyObj),
                              let serialized = String(data: data, encoding: .utf8) {
                        bodyStr = serialized
                        bodyIsJSON = true
                    }
                } else if let bodyMatch = extractOptionValue(from: optPart, key: "body") {
                    bodyStr = bodyMatch
                    bodyIsJSON = Self.looksLikeJSONPayload(bodyMatch)
                }
            }

            if let headersVal = optDict?["headers"] {
                if let str = headersVal as? String {
                    optionHeaderJSON = str
                } else if JSONSerialization.isValidJSONObject(headersVal),
                          let data = try? JSONSerialization.data(withJSONObject: headersVal),
                          let serialized = String(data: data, encoding: .utf8) {
                    optionHeaderJSON = serialized
                }
            }
        }

        let fullUrlStr: String
        if urlPart.lowercased().hasPrefix("http://") || urlPart.lowercased().hasPrefix("https://") {
            fullUrlStr = urlPart
        } else if let base = URL(string: cleanBaseUrl),
                  let resolved = (URL(string: urlPart, relativeTo: base)
                    ?? Self.encodePreservingEscapes(urlPart).flatMap({ URL(string: $0, relativeTo: base) }))?.absoluteString {
            fullUrlStr = resolved
        } else {
            fullUrlStr = cleanBaseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                + "/" + urlPart.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }

        guard let url = URL(string: fullUrlStr)
            ?? Self.encodePreservingEscapes(fullUrlStr).flatMap({ URL(string: $0) }) else {
            throw URLError(.badURL)
        }
        try Self.validateHTTPURL(url)

        var request = URLRequest(url: url)
        request.httpMethod = method
        if !cleanBaseUrl.isEmpty && !Self.containsControlHeaderCharacters(cleanBaseUrl) {
            request.setValue(cleanBaseUrl, forHTTPHeaderField: "Referer")
        }
        Self.applyCustomHeaders(from: source.header, to: &request, sourceBaseURL: cleanBaseUrl)
        Self.applyCustomHeaders(from: optionHeaderJSON, to: &request, sourceBaseURL: cleanBaseUrl)

        if method == "POST", let bodyStr = bodyStr {
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(
                    bodyIsJSON ? "application/json; charset=utf-8" : "application/x-www-form-urlencoded",
                    forHTTPHeaderField: "Content-Type"
                )
            }
            request.httpBody = bodyStr.data(using: .utf8)
        }

        let (data, response) = try await performBoundedRequest(
            request,
            cookieScopeBaseURL: cleanBaseUrl.isEmpty ? url.absoluteString : cleanBaseUrl
        )
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let finalUrl = response.url ?? url
        return (try decodeData(data, response: response), finalUrl)
    }

    private func executeSearchInSession(source: BookSource, keyword: String) async throws -> (String, URL) {
        guard let rawSearchUrl = source.searchUrl, !rawSearchUrl.isEmpty else {
            throw URLError(.badURL)
        }
        
        // Check if GBK/GB18030 encoding is requested in searchUrl
        let lowerRawSearch = rawSearchUrl.lowercased()
        let isGBK = lowerRawSearch.contains("gbk") || lowerRawSearch.contains("gb2312") || lowerRawSearch.contains("gb18030")
        let encodedKey = encodeKeyword(keyword, useGBK: isGBK)
        let cleanBaseUrl = sanitizeUrlString(source.bookSourceUrl)
        let hasScriptTemplate = lowerRawSearch.contains("@js:")
            || lowerRawSearch.contains("<js>")
            || rawSearchUrl.contains("java.")
            || LegadoJSEngine.shared.hasInlineExpressions(rawSearchUrl)

        let replaced: String
        var rawOptionTemplate: String? = nil
        if hasScriptTemplate {
            replaced = LegadoJSEngine.shared.renderUrlTemplate(
                rawSearchUrl,
                baseUrl: cleanBaseUrl,
                key: keyword,
                page: 1,
                encodedKeyOverride: encodedKey
            )
        } else {
            if let rawComma = rawSearchUrl.range(of: ",{") {
                rawOptionTemplate = "{" + String(rawSearchUrl[rawComma.upperBound...])
            }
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
        var bodyIsJSON = false
        var optionHeaderJSON: String? = nil
        
        if let commaRange = replaced.range(of: ",{") {
            urlPart = String(replaced[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let optPart = "{" + String(replaced[commaRange.upperBound...])
            let optDict = parseSearchOptions(from: optPart)
            if let m = (optDict?["method"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
               !m.isEmpty {
                method = m
            } else if optPart.lowercased().contains("'post'") || optPart.lowercased().contains("\"post\"") {
                method = "POST"
            }

            // If the raw option template had a JSON body with {{key}}, substitute JSON-escaped raw keyword
            // instead of percent-encoded query bytes so JSON search APIs receive clean UTF-8 Chinese.
            if let rawOpt = rawOptionTemplate,
               let rawDict = parseSearchOptions(from: rawOpt),
               let rawBody = rawDict["body"] {
                if let rawBodyStr = rawBody as? String,
                   Self.looksLikeJSONPayload(rawBodyStr.replacingOccurrences(of: "{{key}}", with: "x").replacingOccurrences(of: "{key}", with: "x")) {
                    let jsonKey = Self.jsonEscapedStringFragment(keyword)
                    bodyStr = rawBodyStr
                        .replacingOccurrences(of: "{{key}}", with: jsonKey)
                        .replacingOccurrences(of: "{key}", with: jsonKey)
                        .replacingOccurrences(of: "{{page}}", with: "1")
                        .replacingOccurrences(of: "{page}", with: "1")
                    bodyIsJSON = true
                } else if JSONSerialization.isValidJSONObject(rawBody),
                          let data = try? JSONSerialization.data(withJSONObject: rawBody),
                          let rawSerialized = String(data: data, encoding: .utf8) {
                    let jsonKey = Self.jsonEscapedStringFragment(keyword)
                    bodyStr = rawSerialized
                        .replacingOccurrences(of: "{{key}}", with: jsonKey)
                        .replacingOccurrences(of: "{key}", with: jsonKey)
                        .replacingOccurrences(of: "{{page}}", with: "1")
                        .replacingOccurrences(of: "{page}", with: "1")
                    bodyIsJSON = true
                }
            }

            if bodyStr == nil {
                if let bodyObj = optDict?["body"] {
                    if let str = bodyObj as? String {
                        bodyStr = str
                        bodyIsJSON = Self.looksLikeJSONPayload(str)
                    } else if JSONSerialization.isValidJSONObject(bodyObj),
                              let data = try? JSONSerialization.data(withJSONObject: bodyObj),
                              let serialized = String(data: data, encoding: .utf8) {
                        bodyStr = serialized
                        bodyIsJSON = true
                    }
                } else if let bodyMatch = extractOptionValue(from: optPart, key: "body") {
                    bodyStr = bodyMatch
                    bodyIsJSON = Self.looksLikeJSONPayload(bodyMatch)
                }
            }

            if let headersVal = optDict?["headers"] {
                if let str = headersVal as? String {
                    optionHeaderJSON = str
                } else if JSONSerialization.isValidJSONObject(headersVal),
                          let data = try? JSONSerialization.data(withJSONObject: headersVal),
                          let serialized = String(data: data, encoding: .utf8) {
                    optionHeaderJSON = serialized
                }
            }
        }
        
        let fullUrlStr: String
        if urlPart.lowercased().hasPrefix("http://") || urlPart.lowercased().hasPrefix("https://") {
            fullUrlStr = urlPart
        } else if let base = URL(string: cleanBaseUrl),
                  let resolved = (URL(string: urlPart, relativeTo: base)
                    ?? Self.encodePreservingEscapes(urlPart).flatMap({ URL(string: $0, relativeTo: base) }))?.absoluteString {
            fullUrlStr = resolved
        } else {
            fullUrlStr = cleanBaseUrl + (urlPart.hasPrefix("/") ? "" : "/") + urlPart
        }
        
        guard let url = URL(string: fullUrlStr)
            ?? Self.encodePreservingEscapes(fullUrlStr).flatMap({ URL(string: $0) }) else {
            throw URLError(.badURL)
        }
        try Self.validateHTTPURL(url)
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !cleanBaseUrl.isEmpty && !Self.containsControlHeaderCharacters(cleanBaseUrl) {
            request.setValue(cleanBaseUrl, forHTTPHeaderField: "Referer")
        }
        Self.applyCustomHeaders(from: source.header, to: &request, sourceBaseURL: cleanBaseUrl)
        Self.applyCustomHeaders(from: optionHeaderJSON, to: &request, sourceBaseURL: cleanBaseUrl)
        
        if method == "POST", let bodyStr = bodyStr {
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(
                    bodyIsJSON ? "application/json; charset=utf-8" : "application/x-www-form-urlencoded",
                    forHTTPHeaderField: "Content-Type"
                )
            }
            request.httpBody = bodyStr.data(using: .utf8)
        }
        
        let (data, response) = try await performBoundedRequest(
            request,
            cookieScopeBaseURL: cleanBaseUrl.isEmpty ? url.absoluteString : cleanBaseUrl
        )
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

    private static let sharedPublicOrHostingSuffixes: Set<String> = [
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "ac.cn", "gd.cn", "bj.cn", "sh.cn",
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk",
        "com.hk", "net.hk", "org.hk", "edu.hk", "gov.hk",
        "com.tw", "org.tw", "net.tw", "edu.tw", "gov.tw",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp",
        "com.au", "net.au", "org.au", "edu.au",
        "com.sg", "com.br", "net.br", "org.br", "co.kr", "or.kr", "ne.kr",
        "co.nz", "co.in", "com.my", "com.vn", "co.za", "com.mx", "eu.org",
        "github.io", "gitlab.io", "pages.gitlab.io", "bitbucket.io", "github.dev",
        "pages.dev", "workers.dev", "r2.dev", "vercel.app", "netlify.app",
        "herokuapp.com", "onrender.com", "appspot.com", "azurewebsites.net", "cloudfront.net",
        "firebaseapp.com", "web.app", "fly.dev", "railway.app", "surge.sh", "deno.dev",
        "blogspot.com", "wordpress.com", "myshopify.com", "notion.site", "hf.space",
        "zeabur.app", "koyeb.app", "repl.co", "glitch.me",
        "aliyuncs.com", "myqcloud.com", "s3.amazonaws.com", "storage.googleapis.com", "blob.core.windows.net"
    ]

    /// Strict RFC 6454 origin comparison (`scheme` + exact `host` + effective `port`), used to gate
    /// `Authorization` headers across HTTP redirects so credentials never leak to sibling subdomains or ports.
    static func isSameOrigin(_ lhs: URL?, _ rhs: URL?) -> Bool {
        guard let a = lhs, let b = rhs,
              let schemeA = a.scheme?.lowercased(), !schemeA.isEmpty,
              let schemeB = b.scheme?.lowercased(), schemeA == schemeB,
              let hostA = a.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), !hostA.isEmpty,
              let hostB = b.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), hostA == hostB else {
            return false
        }
        func effectivePort(_ url: URL, scheme: String) -> Int {
            if let explicit = url.port { return explicit }
            return scheme == "https" ? 443 : (scheme == "http" ? 80 : -1)
        }
        return effectivePort(a, scheme: schemeA) == effectivePort(b, scheme: schemeB)
    }

    /// Strictly binds Cookies to the source's own host or its subdomains (allowing only an optional
    /// leading `www.` or `m.` alias when the stripped host is NOT itself a public/shared hosting suffix)
    /// and forbids HTTPS -> HTTP downgrade.
    static func isSameCookieDomain(requestURL: URL?, sourceBaseURL: String?) -> Bool {
        guard let rawBase = sourceBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !rawBase.isEmpty else {
            return true
        }
        let cleanBase = rawBase.components(separatedBy: "#").first ?? rawBase
        guard let reqURL = requestURL,
              let baseURL = URL(string: cleanBase),
              let reqHost = reqURL.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), !reqHost.isEmpty,
              let baseHost = baseURL.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), !baseHost.isEmpty else {
            return false
        }
        // Never leak Cookies from an HTTPS source over plaintext HTTP.
        if baseURL.scheme?.lowercased() == "https", reqURL.scheme?.lowercased() != "https" {
            return false
        }
        if reqHost == baseHost {
            return true
        }
        // IPv4 / IPv6 literals must match exactly (no subdomain relation).
        let isIPLiteral: (String) -> Bool = { host in
            host.contains(":") || host.split(separator: ".").allSatisfy { $0.allSatisfy(\.isNumber) }
        }
        if isIPLiteral(reqHost) || isIPLiteral(baseHost) {
            return false
        }
        var root = baseHost
        for prefix in ["www.", "m."] where root.hasPrefix(prefix) {
            let candidate = String(root.dropFirst(prefix.count))
            // Only strip www./m. when the remainder is a real multi-label domain and NOT itself a public/hosting suffix
            // (e.g., www.example.com -> example.com is allowed; www.github.io / m.com.cn stay anchored to full host).
            if candidate.contains(".") && !sharedPublicOrHostingSuffixes.contains(candidate) {
                root = candidate
                break
            }
        }
        return reqHost == root || reqHost.hasSuffix("." + root)
    }

    static func applyCustomHeaders(from headerJSON: String?, to request: inout URLRequest, sourceBaseURL: String? = nil) {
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
            "referer", "cookie", "origin", "content-type"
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
                guard Self.isSameCookieDomain(requestURL: request.url, sourceBaseURL: sourceBaseURL) else {
                    continue
                }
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

    private func parseSearchOptions(from optString: String) -> [String: Any]? {
        if let data = optString.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict
        }
        let normalized = Self.normalizeSingleQuotedJSON(optString)
        if let data = normalized.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict
        }
        return nil
    }

    private static func looksLikeJSONPayload(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")),
              let data = trimmed.data(using: .utf8) else {
            return false
        }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    private static func jsonEscapedStringFragment(_ raw: String) -> String {
        guard let data = try? JSONEncoder().encode(raw),
              let quoted = String(data: data, encoding: .utf8),
              quoted.count >= 2 else {
            return raw
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
        }
        return String(quoted.dropFirst().dropLast())
    }

    private func extractOptionValue(from optString: String, key: String) -> String? {
        if let dict = parseSearchOptions(from: optString), let val = dict[key] as? String {
            return val
        }
        // Regex fallback for quoted or unquoted JS option keys: 'body': '...' or body:'...'
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let pattern = "(?:['\"]?\\b\(escapedKey)\\b['\"]?)\\s*:\\s*(['\"])(.*?)\\1"
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
           let match = regex.firstMatch(in: optString, range: NSRange(optString.startIndex..., in: optString)),
           let range = Range(match.range(at: 2), in: optString) {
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
    
    func decodeData(_ data: Data, response: URLResponse? = nil) throws -> String {
        let declared = Self.declaredCharset(from: response, data: data)
        if let declared {
            if declared.contains("big5") {
                for cfEnc: UInt32 in [UInt32(CFStringEncodings.big5_HKSCS_1999.rawValue), UInt32(CFStringEncodings.big5_E.rawValue), UInt32(CFStringEncodings.big5.rawValue)] {
                    let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc))
                    if let text = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                        return text
                    }
                }
            } else if declared.contains("gb") {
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
                // Legacy GBK/GB18030 sites sometimes misreport charset=utf-8; try GB encodings
                // before falling back to lossy UTF-8 replacement characters.
                for cfEnc: UInt32 in [0x0632, 0x0631, 0x0630] {
                    let nsEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cfEnc))
                    if let text = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                        return text
                    }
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
