import XCTest
@testable import OrbitRing

final class QuickSearchTests: XCTestCase {
    private func item(_ title: String, _ tags: String = "") -> SearchItem {
        SearchItem(title, title, detail: tags, icon: "app", destination: .page(.wheel))
    }

    func testColorsRemainSearchableOnAnExistingSixSectorWheel() {
        let profile = WheelProfile.original(actions: RingAction.dailyDefaults)
        let rows = SearchItem.catalog(profile: profile, scenes: [], plugins: [], favorites: [])
        for title in ["取色 HSL", "取色 HEX", "取色 RGB", "最近颜色", "屏幕取色"] {
            XCTAssertEqual(rows.filter { $0.title == title }.count, 1)
        }
    }

    func testClipboardSearchRespectsPinsAndRecency() {
        var buffer = ClipBuffer()
        buffer.insert("pin-777")
        buffer.togglePin(buffer.items[0].id)
        buffer.insert("777")
        buffer.insert("recent-777")
        buffer.insert("unrelated")
        let rows = buffer.items.map(SearchItem.clip)
        XCTAssertEqual(SearchItem.results(rows, query: "777", scope: .clips).map(\.title),
                       ["pin-777", "recent-777", "777"])
        XCTAssertEqual(SearchItem.results(rows, query: "pin 777", scope: .clips).map(\.title), ["pin-777"])
    }

    func testRankingSpellingAndMultiWordSearch() {
        let rows = [item("其他", "ghost"), item("My Ghost"), item("Ghostty"), item("Ghost"), item("左半屏", "窗口")]
        XCTAssertEqual(SearchItem.results(rows, query: " GHOST ", scope: .all).map(\.title),
                       ["Ghost", "Ghostty", "My Ghost", "其他"])
        for term in ["左半屏", "zuobanping", "ZBP", "窗口  左", "zuo ban"] {
            XCTAssertEqual(SearchItem.results(rows, query: term, scope: .actions).map(\.title), ["左半屏"], term)
        }
        XCTAssertTrue(SearchItem.results(rows, query: "不存在", scope: .all).isEmpty)
        XCTAssertEqual(SearchItem.results(rows, query: "", scope: .all).map(\.id), rows.map(\.id))
    }

    func testDailyWheelUsesBrowserAndScreenshotCommands() {
        func catalog() -> [SearchItem] {
            SearchItem.catalog(profile: .original(actions: RingAction.dailyDefaults), scenes: [], plugins: [], favorites: [])
        }
        let entries = catalog()
        XCTAssertEqual(entries.map(\.id), catalog().map(\.id))
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        let actions = entries.compactMap { item -> RingAction? in
            guard case .action(let action) = item.destination else { return nil }
            return action
        }
        XCTAssertFalse(actions.contains { $0.kind == .search })
        XCTAssertEqual(actions.compactMap(\.browserCommand), BrowserWheel.Command.allCases)
        XCTAssertEqual(actions.compactMap(\.captureCommand), CaptureCommand.allCases)
        XCTAssertEqual(actions.filter { $0.placement == .left }.count, 1)
        XCTAssertEqual(SettingsCategory.matches("超级搜索"), [.shortcuts])
        let matches = SearchItem.results(entries, query: "zd", scope: .actions).map(\.title)
        XCTAssertEqual(matches.first, "置顶")
        XCTAssertTrue(matches.contains("终端"))
        XCTAssertEqual(SearchItem.results(entries, query: "zhongduan", scope: .actions).first?.title, "终端")
        XCTAssertEqual(SearchItem.results(entries, query: "zxh", scope: .actions).first?.title, "最小化")
    }

    func testScriptLibraryEntryOnlyOpensTheEditor() {
        let items = SearchItem.catalog(profile: nil, scenes: [], plugins: [], favorites: [])
        for query in ["脚本库", "script", "本机脚本"] {
            let first = SearchItem.results(items, query: query, scope: .all).first
            guard case .page(.scripts) = first?.destination else {
                XCTFail("Expected the scripts page for " + query)
                continue
            }
        }
    }

    func testIndexReusesOnlyMatchingScopeAndCatalog() {
        let app = SearchItem("a", "Orbit Studio", detail: #"C:\Tools\编辑器"#, icon: "app", scope: .apps,
                             destination: .page(.wheel))
        let base = [item("置顶", "置顶 取消置顶 zd qxzd"), item("终端"), item("左半屏", "窗口"),
                    item("a\"b"), item("Orbit Wheel"), app]
        let index = SearchIndex(base)
        for scope in [SearchScope.all, .apps, .actions, .favorites, .all] {
            for query in ["orbit", "orbit", "左半屏", "zbp 窗口", "zd", "qxzd", "a\"b", #"C:\Tools"#,
                          "Orbit Studio", "o", "", "o", "搜不到"] {
                XCTAssertEqual(index.results(query: query, scope: scope).map(\.id),
                               SearchItem.results(base, query: query, scope: scope).map(\.id))
            }
        }
        XCTAssertEqual(index.results(query: "zd", scope: .all).first?.title, "置顶")
        XCTAssertEqual(index.results(query: "orbit", scope: .apps).map(\.id), ["a"])
        XCTAssertTrue(SearchIndex(Array(base.dropLast())).results(query: "orbit", scope: .apps).isEmpty)
        let many = (0..<100).map { item("hit\($0)") } + [item("hit")]
        let results = SearchIndex(many).results(query: "hit", scope: .all)
        XCTAssertEqual(results.count, 60)
        XCTAssertEqual(results.first?.title, "hit")
        XCTAssertEqual(results.last?.title, "hit58")
    }

    func testFeatureProbesDoNotDisableUnrelatedOperations() {
        #if canImport(OrbitCore)
        let env = ProcessInfo.processInfo.environment
        for (key, enabled) in [("SEARCH", CoreConfig.supportsSearch), ("PLAN", CoreConfig.supportsPlan),
                               ("AUTOMATION", CoreConfig.supportsAutomation)] {
            if let expected = env["ORBITRING_EXPECT_" + key] ?? env["ORBITRING_EXPECT_ENGINE"] {
                XCTAssertEqual(enabled, expected == "rust", key)
            }
        }
        #endif
    }

    func testLimitAndStableOrder() {
        let rows = (0..<150).map { item("应用\($0)") }
        XCTAssertEqual(SearchItem.results(rows, query: "应用", scope: .all).map(\.id), rows.prefix(60).map(\.id))
    }

    func testPrivateResultsRequireExplicitScope() {
        let clip = Clip(text: String(repeating: "a", count: 200) + "secret", date: Date())
        let entries: [SearchItem] = [.clip(clip), .file(URL(fileURLWithPath: "/tmp/secret.txt"), scope: .files)]
        XCTAssertTrue(SearchItem.results(entries, query: "secret", scope: .all).isEmpty)
        XCTAssertTrue(SearchItem.results(entries, query: "", scope: .all).isEmpty)
        XCTAssertEqual(SearchItem.results(entries, query: "secret", scope: .clips).map(\.id), [entries[0].id])
        XCTAssertEqual(SearchItem.results(entries, query: "secret", scope: .files).map(\.id), [entries[1].id])
    }

    func testCatalogIncludesNestedActionsAndOnlyEnabledCommands() {
        var group = RingAction(kind: .group, name: "常用位置")
        group.children = [RingAction(kind: .folder, name: "项目", target: "~/Projects"),
                          RingAction(kind: .unassigned), RingAction(kind: .website, target: "invalid")]
        let profile = WheelProfile(name: "办公", actions: [group])
        let manifest = PluginManifest(format: "OrbitRingPlugin", version: 1, id: "desk", name: "桌面工具",
                                      revision: 1, commands: [.init(id: "focus", name: "进入专注", steps: [])])
        let scene = SavedScene(recipe: SceneRecipe.templates[0])
        let favorite = URL(string: "https://example.com")!
        func rows(_ enabled: Bool) -> [SearchItem] {
            SearchItem.catalog(profile: profile, scenes: [scene],
                               plugins: [InstalledPlugin(manifest: manifest, enabled: enabled)], favorites: [favorite])
        }
        let all = rows(true)
        XCTAssertEqual(all.filter { $0.id.hasPrefix("wheel:") }.map(\.title), ["项目"])
        XCTAssertEqual(all.filter { $0.id.hasPrefix("scene:") }.map(\.title), [scene.recipe.name])
        XCTAssertEqual(all.filter { $0.id.hasPrefix("plugin:") }.map(\.id), ["plugin:desk/focus"])
        XCTAssertFalse(rows(false).contains { $0.id.hasPrefix("plugin:") })
        XCTAssertEqual(SearchItem.results(all, query: "example", scope: .favorites).count, 1)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(all.filter { $0.id.hasPrefix("layout:") }.count, WindowPlacement.allCases.count)
    }

    @MainActor
    func testFilesRejectEscapesHiddenEntriesAndPackages() {
        let roots = [URL(fileURLWithPath: "/tmp/Desk", isDirectory: true)]
        func allowed(_ path: String) -> Bool {
            SearchFiles.allowed(URL(fileURLWithPath: path, isDirectory: false), roots: roots)
        }
        XCTAssertTrue(allowed("/tmp/Desk/Plan/report.pdf"))
        for path in ["/tmp/Desktop/report.pdf", "/tmp/Desk/../other", "/tmp/Desk/.hidden/key", "/tmp/Desk/Editor.app/a"] {
            XCTAssertFalse(allowed(path), path)
        }
        let files = SearchFiles(roots: roots)
        files.update("example")
        files.update("")
        XCTAssertTrue(files.matches.isEmpty)
        XCTAssertTrue(files.status.isEmpty)
    }

    @MainActor
    func testSearchDoesNotInterruptImportOrLocalInput() {
        let model = AppModel(config: Configuration(), persists: false)
        XCTAssertFalse(model.searchShortcut)
        XCTAssertTrue(model.canOpenSearch)
        model.pendingImport = .scene(SavedScene(recipe: SceneRecipe.templates[0]))
        XCTAssertFalse(model.canOpenSearch)
        model.pendingImport = nil
        model.beginSearch()
        XCTAssertFalse(model.canOpenSearch)
        XCTAssertFalse(model.canOpenSettings)
        XCTAssertFalse(SceneShortcuts().available(SceneShortcuts.searchID))
    }
}
