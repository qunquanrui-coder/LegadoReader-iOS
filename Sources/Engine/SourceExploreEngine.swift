import Foundation

public struct ExploreCategory: Identifiable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let urlTemplate: String
    public let groupTitle: String?

    public init(title: String, urlTemplate: String, groupTitle: String? = nil) {
        self.id = "\(title)::\(urlTemplate)"
        self.title = title
        self.urlTemplate = urlTemplate
        self.groupTitle = groupTitle
    }
}

/// Parses Legado `exploreUrl` (classic `title::url` and JSON array formats) and loads category book feeds.
public enum SourceExploreEngine {
    private struct JSONExploreItem: Decodable {
        let title: String?
        let url: String?
    }

    /// Parses supported category entries from `source.exploreUrl`. Skips section-only headers and JS-script templates.
    public static func categories(for source: BookSource, limit: Int = 120) -> [ExploreCategory] {
        guard let raw = source.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return [] }
        let lower = raw.lowercased()
        if lower.hasPrefix("@js:") || lower.hasPrefix("<js") {
            return []
        }

        // Format 1: JSON array of `{ "title": "...", "url": "..." }`
        if raw.hasPrefix("["), let data = raw.data(using: .utf8),
           let items = try? JSONDecoder().decode([JSONExploreItem].self, from: data) {
            var categories: [ExploreCategory] = []
            var currentGroup: String? = nil
            var seen = Set<String>()
            for item in items {
                let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let url = (item.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if title.isEmpty { continue }
                if url.isEmpty {
                    currentGroup = title
                    continue
                }
                guard isSupportedExploreURL(url) else { continue }
                let cat = ExploreCategory(title: title, urlTemplate: url, groupTitle: currentGroup)
                if seen.insert(cat.id).inserted {
                    categories.append(cat)
                    if categories.count >= limit { break }
                }
            }
            return categories
        }

        // Format 2: Classic newline or `&&` delimited `title::url`
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "&&", with: "\n")
        var categories: [ExploreCategory] = []
        var currentGroup: String? = nil
        var seen = Set<String>()
        for line in normalized.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let sep = trimmed.range(of: "::") else { continue }
            let title = String(trimmed[..<sep.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let url = String(trimmed[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            if url.isEmpty {
                currentGroup = title
                continue
            }
            guard isSupportedExploreURL(url) else { continue }
            let cat = ExploreCategory(title: title, urlTemplate: url, groupTitle: currentGroup)
            if seen.insert(cat.id).inserted {
                categories.append(cat)
                if categories.count >= limit { break }
            }
        }
        return categories
    }

    private static func isSupportedExploreURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        if lower.contains("@js:") || lower.contains("<js") || lower.contains("javascript:") {
            return false
        }
        if !url.contains("{{") {
            return url.utf8.count <= 16_384
        }
        return LegadoJSEngine.shared.unsupportedURLTemplateReason(url) == nil
    }

    /// Returns enabled sources that expose at least one valid explore category and a supported book list rule.
    public static func explorableSources(from sources: [BookSource]) -> [BookSource] {
        sources.filter { source in
            guard (source.enabled ?? true), (source.bookSourceType ?? 0) == 0 else { return false }
            guard let rawExplore = source.exploreUrl, !rawExplore.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            let rule: RuleSearch?
            if let explicit = source.ruleExplore,
               let list = explicit.bookList?.trimmingCharacters(in: .whitespacesAndNewlines),
               !list.isEmpty {
                rule = explicit
            } else {
                rule = source.ruleSearch
            }
            guard let listRule = rule?.bookList,
                  !SourceSearchPolicy.supportedSearchListAlternatives(listRule).isEmpty else {
                return false
            }
            return !categories(for: source, limit: 1).isEmpty
        }
    }

    /// Fetches and parses one page of an explore category for a given book source.
    /// Supports both `{{page}}` and `{page}` placeholders as well as Legado `,{method:'POST',...}` options.
    public static func fetchBooks(
        source: BookSource,
        category: ExploreCategory,
        page: Int = 1,
        fetchPage: ((String, String?) async throws -> (String, URL))? = nil
    ) async throws -> [Book] {
        let safePage = max(1, page)
        let cleanBase = source.bookSourceUrl.components(separatedBy: "#").first ?? source.bookSourceUrl
        return try await LegadoJSEngine.shared.withSession(source: source) {
            let html: String
            let finalURL: URL
            if let fetchPage {
                var resolvedTemplate = LegadoJSEngine.shared.renderUrlTemplate(
                    category.urlTemplate,
                    baseUrl: cleanBase,
                    key: "",
                    page: safePage
                )
                .replacingOccurrences(of: "{page}", with: String(safePage))
                if let optRange = resolvedTemplate.range(of: ",{") {
                    resolvedTemplate = String(resolvedTemplate[..<optRange.lowerBound])
                }
                resolvedTemplate = resolvedTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
                try LegadoJSEngine.shared.throwIfSessionFailed()

                let targetURL: String
                if resolvedTemplate.lowercased().hasPrefix("http://") || resolvedTemplate.lowercased().hasPrefix("https://") {
                    targetURL = resolvedTemplate
                } else if let base = URL(string: cleanBase), let abs = URL(string: resolvedTemplate, relativeTo: base)?.absoluteString {
                    targetURL = abs
                } else {
                    targetURL = cleanBase.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + resolvedTemplate.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                }
                (html, finalURL) = try await fetchPage(targetURL, cleanBase)
            } else {
                (html, finalURL) = try await NetworkManager.shared.executeExploreInSession(
                    source: source,
                    urlTemplate: category.urlTemplate,
                    page: safePage
                )
            }
            return try LegadoParser.shared.parseExplore(html: html, baseUrl: finalURL, source: source)
        }
    }
}
