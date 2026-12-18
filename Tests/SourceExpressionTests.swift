import XCTest
@testable import LegadoReader

final class SourceExpressionTests: XCTestCase {
    func testEvaluatesSupportedStringBridgesRegexAndJSONTransforms() {
        let engine = LegadoJSEngine.shared
        let session = LegadoJSSession(sourceIdentifier: "https://fixture.invalid#1")

        let encoded = engine.evaluate(
            script: "var raw = result.trim(); java.put('savedKey', raw); '/search?q=' + java.encodeURI(raw) + '&p=' + page",
            result: "  诡秘之主  ",
            baseUrl: "https://fixture.invalid",
            key: "诡秘之主",
            page: 2,
            session: session
        )
        XCTAssertEqual(encoded, "/search?q=%E8%AF%A1%E7%A7%98%E4%B9%8B%E4%B8%BB&p=2")
        XCTAssertEqual(engine.evaluate(script: "java.get('savedKey')", session: session), "诡秘之主")

        let b64 = engine.evaluate(script: "java.base64Decode(java.base64Encode(result))", result: "第一章 绯红", session: session)
        XCTAssertEqual(b64, "第一章 绯红")

        let md5Full = engine.evaluate(script: "java.md5Encode('abc')", session: session)
        let md5Short = engine.evaluate(script: "java.md5Encode16('abc')", session: session)
        XCTAssertEqual(md5Full?.count, 32)
        XCTAssertEqual(md5Short, String((md5Full ?? "").dropFirst(8).prefix(16)))

        let regexOut = engine.evaluate(
            script: "result.replace(/\\?id=(\\d+)/, '/book/$1.html')",
            result: "https://fixture.invalid?id=4096",
            session: session
        )
        XCTAssertEqual(regexOut, "https://fixture.invalid/book/4096.html")

        let jsonOut = engine.evaluate(
            script: "var obj = JSON.parse(result); obj.book.name + '-' + Math.max(1, parseInt(obj.book.id, 10))",
            result: #"{"book":{"name":"宿命之环","id":"42"}}"#,
            session: session
        )
        XCTAssertEqual(jsonOut, "宿命之环-42")
        XCTAssertNil(session.firstFailure)
    }

    func testSessionsIsolateStoredVariablesAcrossSourcesAndRequests() throws {
        let engine = LegadoJSEngine.shared
        let sourceA = BookSource(bookSourceName: "A", bookSourceUrl: "https://a.invalid")
        let sourceB = BookSource(bookSourceName: "B", bookSourceUrl: "https://b.invalid")

        let outA: String? = engine.withSession(source: sourceA) {
            _ = engine.evaluate(script: "java.put('token', 'secret-a')")
            return engine.evaluate(script: "java.get('token')")
        }
        let outB: String? = engine.withSession(source: sourceB) {
            engine.evaluate(script: "java.get('token')")
        }
        let outANextRequest: String? = engine.withSession(source: sourceA) {
            engine.evaluate(script: "java.get('token')")
        }

        XCTAssertEqual(outA, "secret-a")
        XCTAssertEqual(outB, "", "Variables from source A must never leak into source B")
        XCTAssertEqual(outANextRequest, "", "A finished request session must release its stored variables")
    }

    func testRejectsLoopsDynamicExecutionAndUnsupportedBridgesDeterministically() {
        let engine = LegadoJSEngine.shared
        for disallowed in [
            "while(true) {}",
            "for(var i=0;i<10;i++){}",
            "eval('1+1')",
            "Function('return 1')()",
            "java.ajax('https://fixture.invalid')",
            "window.location"
        ] {
            XCTAssertNotNil(engine.unsupportedReason(script: disallowed), "Must reject: \(disallowed)")
            let session = LegadoJSSession(sourceIdentifier: "https://fixture.invalid#test")
            XCTAssertNil(engine.evaluate(script: disallowed, result: "ok", session: session))
            XCTAssertNotNil(session.firstFailure)
        }
    }

    func testCancelledSessionStopsEvaluationAndThrowsCancellationError() {
        let engine = LegadoJSEngine.shared
        let source = BookSource(bookSourceName: "Cancel", bookSourceUrl: "https://cancel.invalid")
        XCTAssertThrowsError(try engine.withSession(source: source) {
            LegadoJSEngine.currentSession?.cancel()
            _ = engine.evaluate(script: "result.trim()", result: "hello")
            try engine.throwIfSessionFailed()
        }) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testSearchPolicyRejectsCSSPrefixedJavaScriptListAndUnsupportedFieldScripts() {
        XCTAssertTrue(SourceSearchPolicy.supportedSearchListAlternatives("@css:.books@js:result").isEmpty)
        XCTAssertEqual(
            SourceSearchPolicy.supportedSearchListAlternatives("$.data || @css:ul.list li || @js:result")
                .map { $0.trimmingCharacters(in: .whitespaces) },
            ["$.data", "@css:ul.list li"]
        )

        let badFieldSource = BookSource(
            bookSourceName: "BadField",
            bookSourceUrl: "https://fixture.invalid",
            searchUrl: "/s?q={{key}}",
            ruleSearch: RuleSearch(
                bookList: ".item",
                name: "a@text@js:while(true){}",
                author: nil,
                intro: nil,
                coverUrl: nil,
                bookUrl: "a@href",
                lastChapter: nil
            )
        )
        XCTAssertNotNil(SourceSearchPolicy.unsupportedReason(badFieldSource))
    }

    func testAllBundledSourcesPassSearchPolicyAndSupportCoverRegexRules() throws {
        let jsonURL = try XCTUnwrap(Bundle.main.url(forResource: "default_sources", withExtension: "json"))
        let sources = try JSONDecoder().decode(LossyCodableList<BookSource>.self, from: Data(contentsOf: jsonURL)).elements
        XCTAssertEqual(sources.count, 40)
        XCTAssertEqual(Set(sources.map(\.bookSourceUrl)).count, sources.count, "Bundled sources must have unique URLs")
        XCTAssertGreaterThanOrEqual(
            sources.filter { ($0.ruleSearch?.bookList).map(LegadoJSONPath.isJSONRule) ?? false }.count,
            2,
            "Bundled catalog should include live JSON API sources"
        )

        for source in sources {
            XCTAssertNil(
                SourceSearchPolicy.unsupportedReason(source),
                "Bundled source \(source.bookSourceName) (\(source.bookSourceUrl)) should be supported by SourceSearchPolicy"
            )
            XCTAssertNil(source.respondTime, "Bundled sources should not ship pre-baked respondTime badges")
            XCTAssertNotNil(source.displayGroupTag)
        }

        // Verify Legado trailing ### ("only keep formatted replacement of first match") and @js:## compatibility
        let wxsck = try XCTUnwrap(sources.first { $0.bookSourceUrl == "https://www.wxsck.com" })
        let wxsckHTML = """
        <table><tbody><tr>
          <td><a href="/book/48123/">《诡秘之主》</a></td>
          <td>爱潜水的乌贼</td>
        </tr></tbody></table>
        """
        let parsedWxsck = try LegadoParser.shared.parseSearch(
            html: wxsckHTML,
            baseUrl: URL(string: "https://www.wxsck.com")!,
            source: wxsck
        )
        XCTAssertEqual(parsedWxsck.first?.title, "诡秘之主")
        XCTAssertEqual(parsedWxsck.first?.coverUrl, "https://www.wxsck.com/uploads/cover/pic48123.jpg")

        // Verify java.toNumChapter bridge
        let numChap = LegadoJSEngine.shared.evaluate(
            script: "java.toNumChapter(result)",
            result: "第一百二十三章 绯红之主"
        )
        XCTAssertEqual(numChap, "第123章 绯红之主")

        // Verify custom header filtering (self-use headers allowed, dangerous/CRLF headers stripped)
        var req = URLRequest(url: URL(string: "https://fixture.invalid")!)
        NetworkManager.applyCustomHeaders(
            from: #"{"User-Agent":"CustomMobileUA/1.0","Cookie":"session=1","Referer":"https://ref.invalid","Origin":"https://ref.invalid","Host":"evil.invalid","Authorization":"Bearer leak","Accept-Language":"zh-CN"}"#,
            to: &req
        )
        XCTAssertEqual(req.value(forHTTPHeaderField: "User-Agent"), "CustomMobileUA/1.0")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept-Language"), "zh-CN")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Cookie"), "session=1")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Referer"), "https://ref.invalid")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Origin"), "https://ref.invalid")
        XCTAssertNil(req.value(forHTTPHeaderField: "Host"))
        XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))

        let gbkRendered = LegadoJSEngine.shared.renderUrlTemplate(
            "/search.php?q={{key}}&p={{page+1}}",
            baseUrl: "https://fixture.invalid",
            key: "剑来",
            page: 1,
            encodedKeyOverride: "%BD%A3%C0%B4"
        )
        XCTAssertEqual(gbkRendered, "/search.php?q=%BD%A3%C0%B4&p=2")
    }
}
