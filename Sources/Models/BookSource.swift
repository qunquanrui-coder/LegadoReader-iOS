import Foundation

public struct LossyCodableList<Element: Decodable>: Decodable {
    public var elements: [Element]

    private struct ElementWrapper: Decodable {
        var element: Element?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            self.element = try? container.decode(Element.self)
        }
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements: [Element] = []
        while !container.isAtEnd {
            // Decoding the wrapper already consumes one array item, including invalid entries.
            let wrapper = try container.decode(ElementWrapper.self)
            if let element = wrapper.element { elements.append(element) }
        }
        self.elements = elements
    }
}


public struct BookSource: Identifiable, Codable, Equatable, Hashable {
    public var id: String { bookSourceUrl }
    public var bookSourceName: String
    public var bookSourceUrl: String
    public var bookSourceType: Int?
    public var bookSourceGroup: String?
    public var bookSourceComment: String?
    public var header: String?
    public var enabled: Bool?
    public var respondTime: Int?
    public var searchUrl: String?
    public var exploreUrl: String?
    public var ruleSearch: RuleSearch?
    public var ruleExplore: RuleExplore?
    public var ruleBookInfo: RuleBookInfo?
    public var ruleToc: RuleToc?
    public var ruleContent: RuleContent?
    
    public init(
        bookSourceName: String,
        bookSourceUrl: String,
        bookSourceType: Int? = 0,
        bookSourceGroup: String? = nil,
        bookSourceComment: String? = nil,
        header: String? = nil,
        enabled: Bool? = true,
        searchUrl: String? = nil,
        exploreUrl: String? = nil,
        ruleSearch: RuleSearch? = nil,
        ruleExplore: RuleExplore? = nil,
        ruleBookInfo: RuleBookInfo? = nil,
        ruleToc: RuleToc? = nil,
        ruleContent: RuleContent? = nil
    ) {
        self.bookSourceName = bookSourceName
        self.bookSourceUrl = bookSourceUrl
        self.bookSourceType = bookSourceType
        self.bookSourceGroup = bookSourceGroup
        self.bookSourceComment = bookSourceComment
        self.header = header
        self.enabled = enabled
        self.searchUrl = searchUrl
        self.exploreUrl = exploreUrl
        self.ruleSearch = ruleSearch
        self.ruleExplore = ruleExplore
        self.ruleBookInfo = ruleBookInfo
        self.ruleToc = ruleToc
        self.ruleContent = ruleContent
    }

    public var displayGroupTag: String? {
        guard let raw = bookSourceGroup?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.allSatisfy(\.isNumber) else {
            return nil
        }
        return raw
    }

    public var hostDisplayName: String {
        if let host = URL(string: bookSourceUrl)?.host, !host.isEmpty {
            return host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        }
        return bookSourceUrl
    }
}

public struct RuleSearch: Codable, Equatable, Hashable {
    public var bookList: String?
    public var name: String?
    public var author: String?
    public var intro: String?
    public var coverUrl: String?
    public var bookUrl: String?
    public var lastChapter: String?
}

public typealias RuleExplore = RuleSearch

public struct RuleBookInfo: Codable, Equatable, Hashable {
    public var initRule: String?
    public var name: String?
    public var author: String?
    public var intro: String?
    public var coverUrl: String?
    public var lastChapter: String?
    public var tocUrl: String?

    enum CodingKeys: String, CodingKey {
        case initRule = "init"
        case name, author, intro, coverUrl, lastChapter, tocUrl
    }

    public init(
        initRule: String? = nil,
        name: String? = nil,
        author: String? = nil,
        intro: String? = nil,
        coverUrl: String? = nil,
        lastChapter: String? = nil,
        tocUrl: String? = nil
    ) {
        self.initRule = initRule
        self.name = name
        self.author = author
        self.intro = intro
        self.coverUrl = coverUrl
        self.lastChapter = lastChapter
        self.tocUrl = tocUrl
    }
}

public struct RuleToc: Codable, Equatable, Hashable {
    public var chapterList: String?
    public var chapterName: String?
    public var chapterUrl: String?
    /// Legado's "next catalogue page" rule (selector, `@js:` script or `text.下一页` style).
    public var nextTocUrl: String? = nil
}

public struct RuleContent: Codable, Equatable, Hashable {
    public var content: String?
    public var nextContentUrl: String?
    public var replaceRegex: String?
}
