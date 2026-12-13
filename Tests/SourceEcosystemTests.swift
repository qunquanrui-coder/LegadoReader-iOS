import XCTest
@testable import LegadoReader

final class SourceEcosystemTests: XCTestCase {
    private func isolatedDefaults(prefix: String) throws -> UserDefaults {
        let suite = "\(prefix).\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    // MARK: - Module B: Native JSONPath Engine
    func testJSONPathEndToEndSearchTocAndContent() async throws {
        let apiSource = BookSource(
            bookSourceName: "极速接口源",
            bookSourceUrl: "https://api.example.invalid",
            searchUrl: "/api/search?q={{key}}&p={{page}}",
            ruleSearch: RuleSearch(
                bookList: "$.result[*]",
                name: "$.bookTitle",
                author: "$.bookAuthor",
                intro: "$.bookDesc",
                coverUrl: "$.coverPath##^##https://img.example.invalid/",
                bookUrl: "/api/book/{{$.bookId}}",
                lastChapter: "$.latestName"
            ),
            ruleBookInfo: RuleBookInfo(
                initRule: "$.data",
                tocUrl: "/api/toc/{{$.id}}"
            ),
            ruleToc: RuleToc(
                chapterList: "$..chapters[*]",
                chapterName: "$.title",
                chapterUrl: "/api/chapter/{{$.cid}}"
            ),
            ruleContent: RuleContent(
                content: "$.data.content",
                nextContentUrl: "$.data.nextPage"
            )
        )

        XCTAssertNil(SourceSearchPolicy.unsupportedReason(apiSource))

        let searchJSON = """
        {
          "code": 0,
          "result": [
            {
              "bookId": 4201,
              "bookTitle": "大道朝天",
              "bookAuthor": "猫腻",
              "bookDesc": "千里杀一人，十步不愿行。",
              "coverPath": "covers/4201.jpg",
              "latestName": "第一百章 飞升"
            }
          ]
        }
        """
        let baseURL = URL(string: "https://api.example.invalid/api/search?q=test")!
        let books = try LegadoParser.shared.parseSearch(html: searchJSON, baseUrl: baseURL, source: apiSource)
        XCTAssertEqual(books.count, 1)
        XCTAssertEqual(books[0].title, "大道朝天")
        XCTAssertEqual(books[0].author, "猫腻")
        XCTAssertEqual(books[0].bookUrl, "https://api.example.invalid/api/book/4201")
        XCTAssertEqual(books[0].coverUrl, "https://img.example.invalid/covers/4201.jpg")

        let bookInfoJSON = #"{"data":{"id":4201,"name":"大道朝天"}}"#
        let tocJSON = """
        {
          "nested": {
            "chapters": [
              {"cid": "c1", "title": "第一章 井九"},
              {"cid": "c2", "title": "第二章 青山"}
            ]
          }
        }
        """
        let tocResult = try await LegadoParser.shared.fetchToc(
            bookUrl: books[0].bookUrl,
            source: apiSource,
            fetchPage: { url, _ in
                if url.contains("/api/book/4201") {
                    return (bookInfoJSON, URL(string: url)!)
                }
                return (tocJSON, URL(string: url)!)
            }
        )
        XCTAssertTrue(tocResult.complete)
        XCTAssertEqual(tocResult.chapters.count, 2)
        XCTAssertEqual(tocResult.chapters[0].title, "第一章 井九")
        XCTAssertEqual(tocResult.chapters[0].url, "https://api.example.invalid/api/chapter/c1")

        let page1JSON = #"{"data":{"content":"青山峰顶云雾缭绕。","nextPage":"/api/chapter/c1?p=2"}}"#
        let page2JSON = #"{"data":{"content":"井九抬眼望向远方。","nextPage":""}}"#
        let loader = ChapterContentLoader(fetchPage: { url, _ in
            if url.contains("p=2") { return (page2JSON, URL(string: url)!) }
            return (page1JSON, URL(string: url)!)
        })
        let complete = try await loader.load(chapter: tocResult.chapters[0], source: apiSource, referer: books[0].bookUrl)
        XCTAssertEqual(complete.pageCount, 2)
        XCTAssertTrue(complete.text.contains("青山峰顶云雾缭绕。"))
        XCTAssertTrue(complete.text.contains("井九抬眼望向远方。"))
    }

    func testPlainTextJSResultContentDoesNotWrapHTML() throws {
        let txtSource = BookSource(
            bookSourceName: "纯文本CDN源",
            bookSourceUrl: "https://cdn.example.invalid",
            ruleContent: RuleContent(content: "@js:result")
        )
        let plain = "第一段正文内容。\n第二段正文内容。"
        let parsed = try LegadoParser.shared.parseContent(
            html: plain,
            baseUrl: URL(string: "https://cdn.example.invalid/1.txt")!,
            source: txtSource
        )
        XCTAssertTrue(parsed.contains("第一段正文内容。"))
        XCTAssertTrue(parsed.contains("第二段正文内容。"))
        XCTAssertFalse(parsed.contains("<html>"))
    }

    // MARK: - Module C: Filtered Import & Health Priority Ranking
    func testSourceImportOnlySupportedFiltersUnsupportedRules() {
        let validCSS = BookSource(
            bookSourceName: "CSS源",
            bookSourceUrl: "https://css.invalid",
            searchUrl: "/s?q={{key}}",
            ruleSearch: RuleSearch(bookList: ".item", name: "a@text", bookUrl: "a@href")
        )
        let validJSON = BookSource(
            bookSourceName: "JSON源",
            bookSourceUrl: "https://json.invalid",
            searchUrl: "/api?q={{key}}",
            ruleSearch: RuleSearch(bookList: "$.data[*]", name: "$.title", bookUrl: "$.url")
        )
        let unsupportedJS = BookSource(
            bookSourceName: "重JS源",
            bookSourceUrl: "https://js.invalid",
            searchUrl: "/s?q={{key}}",
            ruleSearch: RuleSearch(bookList: "@js:java.ajax(baseUrl)", name: "a@text", bookUrl: "a@href")
        )

        let report = SourceImportPolicy.merge(
            existing: [],
            incoming: [validCSS, validJSON, unsupportedJS],
            updateExisting: true,
            onlySupported: true
        )
        XCTAssertEqual(report.added, 2)
        XCTAssertEqual(report.filteredUnsupported, 1)
        XCTAssertEqual(report.sources.map(\.bookSourceUrl), ["https://css.invalid", "https://json.invalid"])
    }

    func testSourceHealthTrackerPrioritizesFastHealthyAndDemotesFailingSources() throws {
        let defaults = try isolatedDefaults(prefix: "SourceHealthTrackerTests")
        let tracker = SourceHealthTracker(defaults: defaults, storageKey: "health_test")

        let slow = BookSource(bookSourceName: "慢源", bookSourceUrl: "https://slow.invalid", searchUrl: "/s?q={{key}}", ruleSearch: RuleSearch(bookList: ".item"))
        let broken = BookSource(bookSourceName: "故障源", bookSourceUrl: "https://broken.invalid", searchUrl: "/s?q={{key}}", ruleSearch: RuleSearch(bookList: ".item"))
        let fast = BookSource(bookSourceName: "快源", bookSourceUrl: "https://fast.invalid", searchUrl: "/s?q={{key}}", ruleSearch: RuleSearch(bookList: ".item"))

        // Untested sources keep stable original order
        XCTAssertEqual(tracker.prioritized([slow, broken, fast]).map(\.bookSourceUrl), [slow.bookSourceUrl, broken.bookSourceUrl, fast.bookSourceUrl])

        tracker.recordSuccess(sourceURL: fast.bookSourceUrl, latencyMs: 320)
        tracker.recordSuccess(sourceURL: slow.bookSourceUrl, latencyMs: 4200)
        tracker.recordFailure(sourceURL: broken.bookSourceUrl)
        tracker.recordFailure(sourceURL: broken.bookSourceUrl)

        let ranked = tracker.prioritized([slow, broken, fast])
        XCTAssertEqual(ranked.first?.bookSourceUrl, fast.bookSourceUrl)
        XCTAssertEqual(ranked.last?.bookSourceUrl, broken.bookSourceUrl)
    }

    // MARK: - Module D: Global Purify Rules & ExploreUrl Discovery
    func testPurifyRuleEngineStripsAdsProtectsProseAndImportsJSON() throws {
        let defaults = try isolatedDefaults(prefix: "PurifyRuleEngineTests")
        let engine = PurifyRuleEngine(defaults: defaults, rulesKey: "rules", enabledKey: "enabled")

        let dirty = """
        请记住本站域名：www.pirate-example.com
        陈平安背起剑匣，踩着青石板路缓缓前行（www.biquge-ad.cc），晨雾在远山间流动。
        本章未完，请点击下一页继续阅读。
        （求月票）
        https://www.ad-site.xyz/read
        他回头望了一眼小镇的炊烟，轻轻叹了口气。\u{200B}
        """
        let clean = engine.purify(dirty)
        XCTAssertFalse(clean.contains("请记住本站域名"))
        XCTAssertFalse(clean.contains("www.biquge-ad.cc"))
        XCTAssertFalse(clean.contains("点击下一页继续阅读"))
        XCTAssertFalse(clean.contains("求月票"))
        XCTAssertFalse(clean.contains("ad-site.xyz"))
        XCTAssertFalse(clean.contains("\u{200B}"))
        XCTAssertTrue(clean.contains("陈平安背起剑匣，踩着青石板路缓缓前行，晨雾在远山间流动。"))
        XCTAssertTrue(clean.contains("他回头望了一眼小镇的炊烟，轻轻叹了口气。"))

        // Circuit breaker prevents an overly broad custom rule from erasing >60% of a chapter
        XCTAssertTrue(engine.addCustomRule(name: "过宽规则", pattern: "[\\s\\S]+", replacement: "", isRegex: true))
        let longChapter = String(repeating: "这是一段正常的小说正文内容，讲述少年的冒险故事。", count: 6)
        XCTAssertEqual(engine.purify(longChapter), longChapter)
        engine.resetToBuiltIn()

        // Import Legado ReplaceRule JSON & reject ReDoS trap
        let json = """
        [
          {"name": "合法净化", "group": "社区", "pattern": "【广告】", "replacement": "", "isRegex": false, "isEnabled": true},
          {"name": "危险回溯", "group": "恶意", "pattern": "(.+)+$", "replacement": "", "isRegex": true, "isEnabled": true}
        ]
        """
        let report = try engine.importRulesFromJSON(json)
        XCTAssertEqual(report.added, 1)
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(engine.purify("正文【广告】内容"), "正文内容")
    }

    func testSourceExploreEngineParsesClassicAndJSONCategoriesAndFetchesBooks() async throws {
        let classicSource = BookSource(
            bookSourceName: "分类HTML源",
            bookSourceUrl: "https://explore.invalid",
            searchUrl: "/s?q={{key}}",
            exploreUrl: "热门榜单::\n玄幻::/sort/1/{{page}}.html\n都市::/sort/2/{{page}}.html&&完本::/finish/{{page}}.html",
            ruleSearch: RuleSearch(bookList: ".book", name: "a@text", author: ".author@text", bookUrl: "a@href")
        )
        let classicCats = SourceExploreEngine.categories(for: classicSource)
        XCTAssertEqual(classicCats.map(\.title), ["玄幻", "都市", "完本"])
        XCTAssertEqual(classicCats.first?.groupTitle, "热门榜单")
        XCTAssertEqual(SourceExploreEngine.explorableSources(from: [classicSource]).count, 1)

        let jsonExploreSource = BookSource(
            bookSourceName: "分类JSON源",
            bookSourceUrl: "https://json-explore.invalid",
            searchUrl: "/api/s?q={{key}}",
            exploreUrl: """
            [{"title":"频道","url":""},{"title":"新书","url":"/api/new?page={{page}}"}]
            """,
            ruleSearch: RuleSearch(bookList: "$.list[*]", name: "$.title", author: "$.author", bookUrl: "/book/{{$.id}}")
        )
        let jsonCats = SourceExploreEngine.categories(for: jsonExploreSource)
        XCTAssertEqual(jsonCats.count, 1)
        XCTAssertEqual(jsonCats[0].title, "新书")

        let fetched = try await SourceExploreEngine.fetchBooks(
            source: jsonExploreSource,
            category: jsonCats[0],
            page: 2,
            fetchPage: { url, _ in
                XCTAssertEqual(url, "https://json-explore.invalid/api/new?page=2")
                return (#"{"list":[{"id":77,"title":"雪中悍刀行","author":"烽火戏诸侯"}]}"#, URL(string: url)!)
            }
        )
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].title, "雪中悍刀行")
        XCTAssertEqual(fetched[0].bookUrl, "https://json-explore.invalid/book/77")

        // Performance & limit regression: 400 sources x 40 categories must scan rapidly without stalling main thread
        let manyCategories = (1...40).map { "分类\($0)::/cat/\($0)/{{page}}.html" }.joined(separator: "\n")
        let bulkSources = (0..<400).map { idx in
            BookSource(
                bookSourceName: "批量源\(idx)",
                bookSourceUrl: "https://bulk-\(idx).invalid",
                searchUrl: "/s?q={{key}}",
                exploreUrl: manyCategories,
                ruleSearch: RuleSearch(bookList: ".book", name: "a@text", bookUrl: "a@href")
            )
        }
        let started = Date()
        let explorable = SourceExploreEngine.explorableSources(from: bulkSources)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(explorable.count, 400)
        XCTAssertLessThan(elapsed, 2.0, "Scanning 400 explorable sources should complete rapidly")
        XCTAssertEqual(SourceExploreEngine.categories(for: bulkSources[0], limit: 5).count, 5)
    }
}
