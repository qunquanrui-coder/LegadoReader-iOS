import Foundation
import SwiftSoup

/// Only a successful, fully traversed chapter may be written to the chapter cache.
public struct CompleteChapterContent {
    public let text: String
    public let chapterURL: String
    public let sourceURL: String
    public let pageCount: Int
}

public enum ChapterLoadingError: LocalizedError {
    case missingContent
    case incompletePage(Int)
    case paginationLoop
    case pageLimit
    case differentChapter
    case ambiguousNextPage

    public var errorDescription: String? {
        switch self {
        case .missingContent: return "未能解析章节正文，请重试或切换书源。"
        case .incompletePage(let page): return "本章尚未加载完整：第 \(page) 页加载失败，请重试。"
        case .paginationLoop: return "本章分页链接重复，正文尚未加载完整，请重试或切换书源。"
        case .pageLimit: return "本章分页数量异常，正文尚未加载完整，请切换书源。"
        case .differentChapter: return "书源分页指向了其他章节，已停止加载，请切换书源。"
        case .ambiguousNextPage: return "检测到本章还有后续页，但无法确认分页链接，请重试或切换书源。"
        }
    }
}

/// Shared by the reader, prefetch, downloads and detached speech playback.
public final class ChapterContentLoader {
    public typealias FetchPage = (String, String?) async throws -> (String, URL)
    public static let shared = ChapterContentLoader()
    private static let titlePageCounterRegex = try? NSRegularExpression(
        pattern: "(?:[（(\\[【]\\s*(?:第\\s*)?(\\d{1,2})\\s*[/／]\\s*(\\d{1,2})\\s*(?:[页頁])?\\s*[）)\\]】]|(?:第\\s*)?(\\d{1,2})\\s*[/／]\\s*(\\d{1,2})\\s*[页頁])"
    )
    private static let pagerCounterRegex = try? NSRegularExpression(
        pattern: "(?:^|\\D)(\\d{1,2})\\s*[/／]\\s*(\\d{1,2})(?:\\D|$)"
    )
    private let customFetchPage: FetchPage?
    private let maxPages: Int

    private static func hasActivePageCounter(in value: String, requireMarker: Bool) -> Bool {
        let regex = requireMarker ? titlePageCounterRegex : pagerCounterRegex
        guard let regex else { return false }
        let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)
        for match in regex.matches(in: value, range: fullRange) {
            let pair: (Int, Int)?
            if match.numberOfRanges >= 3,
               let r1 = Range(match.range(at: 1), in: value),
               let r2 = Range(match.range(at: 2), in: value),
               let c = Int(value[r1]), let t = Int(value[r2]) {
                pair = (c, t)
            } else if match.numberOfRanges >= 5,
                      let r3 = Range(match.range(at: 3), in: value),
                      let r4 = Range(match.range(at: 4), in: value),
                      let c = Int(value[r3]), let t = Int(value[r4]) {
                pair = (c, t)
            } else {
                pair = nil
            }
            if let (current, total) = pair, current >= 1, current < total, total <= 50 {
                return true
            }
        }
        return false
    }

    public init(maxPages: Int = 100, fetchPage: FetchPage? = nil) {
        self.maxPages = max(1, maxPages)
        self.customFetchPage = fetchPage
    }

    public func load(chapter: Chapter, source: BookSource, referer: String?,
                     nextChapterURL: String? = nil, bookTitle: String? = nil) async throws -> CompleteChapterContent {
        try await LegadoJSEngine.shared.withSession(source: source) {
            let result = try await loadInSession(chapter: chapter, source: source, referer: referer, nextChapterURL: nextChapterURL, bookTitle: bookTitle)
            try LegadoJSEngine.shared.throwIfSessionFailed()
            return result
        }
    }

    private func loadInSession(chapter: Chapter, source: BookSource, referer: String?,
                               nextChapterURL: String?, bookTitle: String? = nil) async throws -> CompleteChapterContent {
        var requestedURL = chapter.url
        var previousURL = referer
        var visited = Set<String>()
        var pages: [String] = []
        var firstURL: URL?

        while true {
            try Task.checkCancellation()
            guard pages.count < maxPages else { throw ChapterLoadingError.pageLimit }
            let requestedKey = canonicalURL(requestedURL)
            guard visited.insert(requestedKey).inserted else { throw ChapterLoadingError.paginationLoop }
            let html: String
            let finalURL: URL
            do {
                if let customFetchPage {
                    (html, finalURL) = try await customFetchPage(requestedURL, previousURL)
                } else {
                    (html, finalURL) = try await NetworkManager.shared.fetchString(
                        from: requestedURL,
                        referer: previousURL,
                        headerJSON: source.header,
                        sourceBaseURL: source.bookSourceUrl
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if pages.isEmpty { throw error }
                throw ChapterLoadingError.incompletePage(pages.count + 1)
            }
            try Task.checkCancellation()
            let finalKey = canonicalURL(finalURL.absoluteString)
            if finalKey != requestedKey {
                guard visited.insert(finalKey).inserted else { throw ChapterLoadingError.paginationLoop }
            }
            if firstURL == nil { firstURL = finalURL }
            let isJSONResponse = LegadoJSONPath.parseJSON(from: html) != nil
            let doc: Document? = isJSONResponse ? nil : (try? SwiftSoup.parse(html, finalURL.absoluteString))
            if let doc {
                try validateChapterTitle(doc, expected: chapter.title)
            }
            let text = try LegadoParser.shared.parseContent(html: html, baseUrl: finalURL, source: source, bookTitle: bookTitle, parsedDocument: doc)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ChapterLoadingError.missingContent
            }
            // Repeated pages under different URLs are not evidence of a complete chapter.
            guard pages.last != text else { throw ChapterLoadingError.paginationLoop }
            pages.append(text)

            guard let next = try nextPage(rawResponse: html, in: doc, baseURL: finalURL, firstURL: firstURL!,
                                          source: source, nextChapterURL: nextChapterURL) else { break }
            previousURL = finalURL.absoluteString
            requestedURL = next
        }
        try Task.checkCancellation()
        return CompleteChapterContent(text: pages.joined(separator: "\n\n"), chapterURL: chapter.url,
                                      sourceURL: source.bookSourceUrl, pageCount: pages.count)
    }

    private func nextPage(rawResponse: String, in doc: Document?, baseURL: URL, firstURL: URL,
                          source: BookSource, nextChapterURL: String?) throws -> String? {
        if doc == nil {
            // JSON response: only follow an explicit JSONPath nextContentUrl rule
            guard let rule = source.ruleContent?.nextContentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rule.isEmpty,
                  LegadoJSEngine.shared.unsupportedRuleReason(rule) == nil,
                  let candidate = LegadoParser.shared.extractValue(fromRawResponse: rawResponse, rule: rule, baseUrl: baseURL, isURLField: true),
                  !candidate.isEmpty else {
                return nil
            }
            guard let url = URL(string: candidate, relativeTo: baseURL)?.absoluteURL,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                throw ChapterLoadingError.ambiguousNextPage
            }
            let key = canonicalURL(url.absoluteString)
            if nextChapterURL.map({ canonicalURL($0) == key }) == true { return nil }
            guard url.host?.lowercased() == firstURL.host?.lowercased() else {
                throw ChapterLoadingError.ambiguousNextPage
            }
            return url.absoluteString
        }
        guard let doc else { return nil }
        let pageText = (try? doc.body()?.text()) ?? ""
        let titleElements = (try? doc.select("h1, title").array()) ?? []
        let pagerElements = (try? doc.select(".pagination, .pager, .pagebar").array()) ?? []
        let counterShowsMore = titleElements.contains { element in
            Self.hasActivePageCounter(in: (try? element.text()) ?? "", requireMarker: true)
        } || pagerElements.contains { element in
            Self.hasActivePageCounter(in: (try? element.text()) ?? "", requireMarker: false)
        }
        let unfinished = counterShowsMore || pageText.range(of: "本章未完|本章未完結|点击下一页|點擊下一頁|下一页继续|下一頁繼續",
                                                           options: .regularExpression) != nil
        let anchors = (try? doc.select("a[href]").array()) ?? []
        var candidate: String?
        var fromRule = false
        if let rule = source.ruleContent?.nextContentUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rule.isEmpty,
           LegadoJSEngine.shared.unsupportedRuleReason(rule) == nil {
            candidate = LegadoParser.shared.extractValue(from: doc, rule: rule, baseUrl: baseURL)
            fromRule = candidate != nil
        }
        if candidate == nil {
            for anchor in anchors {
                let label = (try? anchor.text()) ?? ""
                let compact = label.replacingOccurrences(of: "\\s+|[»›>→]", with: "", options: .regularExpression).lowercased()
                let isNextPage = ["下一页", "下页", "下一頁", "下頁", "nextpage"].contains(compact)
                if anchor.hasAttr("disabled") || (try? anchor.attr("aria-disabled")) == "true" { continue }
                if isNextPage, let href = try? anchor.attr("href"), !href.isEmpty {
                    candidate = href
                    break
                }
            }
        }
        guard let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            if unfinished { throw ChapterLoadingError.ambiguousNextPage }
            return nil
        }
        guard let url = URL(string: value, relativeTo: baseURL)?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            // An active but unsupported link is not proof that the chapter has ended.
            throw ChapterLoadingError.ambiguousNextPage
        }
        let key = canonicalURL(url.absoluteString)
        let disabledTarget = anchors.contains { anchor in
            guard let href = try? anchor.attr("href"), let target = URL(string: href, relativeTo: baseURL),
                  canonicalURL(target.absoluteString) == key else { return false }
            return href == "#" || anchor.hasAttr("disabled") || (try? anchor.attr("aria-disabled")) == "true"
        }
        if disabledTarget {
            if unfinished { throw ChapterLoadingError.ambiguousNextPage }
            return nil
        }
        let pointsToNextChapter = nextChapterURL.map { canonicalURL($0) == key } ?? false
        let labelSaysNextChapter = anchors.contains { anchor in
            guard let href = try? anchor.attr("href"),
                  let target = URL(string: href, relativeTo: baseURL)?.absoluteURL,
                  canonicalURL(target.absoluteString) == key else { return false }
            let label = (try? anchor.text()) ?? ""
            return label.contains("下一章") || label.contains("下章") || label.lowercased().contains("next chapter")
        }
        if pointsToNextChapter || labelSaysNextChapter {
            if unfinished { throw ChapterLoadingError.ambiguousNextPage }
            return nil
        }
        guard url.host?.lowercased() == firstURL.host?.lowercased() else {
            throw ChapterLoadingError.ambiguousNextPage
        }
        // A source's explicit rule is authoritative. Generic links require the same chapter URL stem.
        if !fromRule && chapterStem(url) != chapterStem(firstURL) {
            throw ChapterLoadingError.ambiguousNextPage
        }
        return url.absoluteString
    }

    private func validateChapterTitle(_ doc: Document, expected: String) throws {
        let title = (try? doc.select("h1").first()?.text()) ?? ""
        guard title.range(of: "第[0-9零〇一二两三四五六七八九十百千万]+[章节回]", options: .regularExpression) != nil else { return }
        func normalized(_ value: String) -> String {
            let withoutPage = value.replacingOccurrences(of: "[（(]\\s*\\d+\\s*[/／]\\s*\\d+\\s*[)）]|第\\s*\\d+\\s*页",
                                                        with: "", options: .regularExpression)
            return ChapterTextFormatter.normalizeTitle(withoutPage)
        }
        let expectedTitle = normalized(expected)
        guard !expectedTitle.isEmpty else { return }
        if let actualNumber = chapterNumber(title), let expectedNumber = chapterNumber(expected) {
            guard actualNumber == expectedNumber else { throw ChapterLoadingError.differentChapter }
            return
        }
        let actualNormalized = normalized(title)
        if actualNormalized.contains(expectedTitle) { return }
        let actualName = ChapterTextFormatter.chapterNamePart(title)
        let expectedName = ChapterTextFormatter.chapterNamePart(expected)
        if !expectedName.isEmpty && !actualName.isEmpty && (actualName.contains(expectedName) || expectedName.contains(actualName)) {
            return
        }
        throw ChapterLoadingError.differentChapter
    }

    private func chapterNumber(_ title: String) -> Int? {
        guard let token = ChapterTextFormatter.chapterNumberToken(title) else { return nil }
        if let number = Int(token) { return number }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3,
                                         "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        let units: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
        if token.allSatisfy({ digits[$0] != nil }) {
            var direct = 0
            for ch in token {
                let (mul, o1) = direct.multipliedReportingOverflow(by: 10)
                if o1 { return nil }
                let (sum, o2) = mul.addingReportingOverflow(digits[ch] ?? 0)
                if o2 { return nil }
                direct = sum
            }
            return direct
        }
        var total = 0, section = 0, digit = 0
        for character in token {
            if let value = digits[character] { digit = value }
            else if let unit = units[character] {
                let mult = (digit == 0 && unit == 10) ? 1 : digit
                let (term, o1) = mult.multipliedReportingOverflow(by: unit)
                if o1 { return nil }
                let (sum, o2) = section.addingReportingOverflow(term)
                if o2 { return nil }
                section = sum
                digit = 0
            }
            else if character == "万" {
                let (secSum, o1) = section.addingReportingOverflow(digit)
                if o1 { return nil }
                let (mul, o2) = secSum.multipliedReportingOverflow(by: 10_000)
                if o2 { return nil }
                let (totSum, o3) = total.addingReportingOverflow(mul)
                if o3 { return nil }
                total = totSum; section = 0; digit = 0
            }
            else { return nil }
        }
        let (s1, o1) = total.addingReportingOverflow(section)
        if o1 { return nil }
        let (res, o2) = s1.addingReportingOverflow(digit)
        return o2 ? nil : res
    }

    private func chapterStem(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        components.fragment = nil
        let filteredQuery = components.queryItems?.filter { !["page", "p", "pageno"].contains($0.name.lowercased()) }
        components.queryItems = filteredQuery?.isEmpty == true ? nil : filteredQuery
        components.path = url.path.replacingOccurrences(of: "[_-]\\d+(?=\\.[A-Za-z]+$)", with: "", options: .regularExpression)
        return components.string ?? url.absoluteString
    }

    private func canonicalURL(_ value: String) -> String {
        let clean = value.components(separatedBy: ",{").first ?? value
        var components = URLComponents(string: clean)
        components?.fragment = nil
        return components?.string ?? clean
    }
}
