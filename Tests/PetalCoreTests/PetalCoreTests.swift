import XCTest
@testable import PetalCore

/// Builds the shape `CGSCopyManagedDisplaySpaces` returns (probed on macOS 27.0.1).
private func space(_ id: Int, _ uuid: String, type: Int = 0) -> [String: Any] {
    ["id64": id, "ManagedSpaceID": id, "type": type, "uuid": uuid]
}

private func display(_ id: String, current: String, _ spaces: [[String: Any]]) -> [String: Any] {
    ["Display Identifier": id, "Current Space": ["uuid": current], "Spaces": spaces]
}

final class SpacesTests: XCTestCase {
    // T-1
    func testOneDisplayNumbersInOrder() {
        let raw = [display("D1", current: "a", [space(1, "a"), space(2, "b"), space(3, "c")])]
        let snap = Spaces.parse(raw)
        XCTAssertEqual(snap.desktops.map(\.uuid), ["a", "b", "c"])
        XCTAssertEqual(snap.desktops.map(\.number), [1, 2, 3])
        XCTAssertEqual(snap.desktops.map(\.defaultName), ["Desktop 1", "Desktop 2", "Desktop 3"])
    }

    // T-33
    func testBarLabelsMatchDesktopsByPosition() {
        let raw = [
            display("D1", current: "a", [space(1, "a"), space(9, "fs", type: 4), space(2, "b")]),
            display("D2", current: "c", [space(3, "c")]),
        ]
        let snap = Spaces.parse(raw)
        XCTAssertEqual(snap.barDesktops(on: "D1", labels: 3)?.map { $0?.uuid }, ["a", nil, "b"])
        XCTAssertEqual(snap.barDesktops(on: "D2", labels: 1)?.map { $0?.uuid }, ["c"])
        XCTAssertNil(snap.barDesktops(on: "D1", labels: 2))
        XCTAssertNil(snap.barDesktops(on: "nope", labels: 1))
    }

    // T-2
    func testFullScreenSpaceIsSkipped() {
        let raw = [display("D1", current: "a", [space(1, "a"), space(9, "fs", type: 4), space(2, "b")])]
        let snap = Spaces.parse(raw)
        XCTAssertEqual(snap.desktops.map(\.uuid), ["a", "b"])
        XCTAssertEqual(snap.desktops.last?.defaultName, "Desktop 2")
    }

    // T-3
    func testNumberingRestartsPerDisplay() {
        let raw = [
            display("D1", current: "a", [space(1, "a"), space(2, "b")]),
            display("D2", current: "d", [space(3, "c"), space(4, "d")]),
        ]
        let snap = Spaces.parse(raw)
        XCTAssertEqual(snap.desktops.map(\.number), [1, 2, 1, 2])
        XCTAssertEqual(snap.desktops.map(\.display), ["D1", "D1", "D2", "D2"])
    }

    // T-4
    func testMalformedInputNeverCrashes() {
        XCTAssertTrue(Spaces.parse(nil).desktops.isEmpty)
        XCTAssertTrue(Spaces.parse([Any]()).desktops.isEmpty)
        XCTAssertTrue(Spaces.parse("garbage").desktops.isEmpty)
        let raw: [Any] = [
            42,
            ["Display Identifier": "D1", "Spaces": "nope"],
            display("D2", current: "x", [["id64": 5, "type": 0], space(6, "ok")]),
        ]
        let snap = Spaces.parse(raw)
        XCTAssertEqual(snap.desktops.map(\.uuid), ["ok"])
        XCTAssertEqual(snap.desktops.first?.number, 1)
    }

    // T-5
    func testCurrentSpacePerDisplay() {
        let raw = [
            display("D1", current: "b", [space(1, "a"), space(2, "b")]),
            display("D2", current: "c", [space(3, "c")]),
        ]
        XCTAssertEqual(Spaces.parse(raw).current, ["D1": "b", "D2": "c"])
    }

    // T-6
    func testActiveLookup() {
        let raw = [display("D1", current: "a", [space(1, "a"), space(7, "fs", type: 4)])]
        let snap = Spaces.parse(raw)
        XCTAssertEqual(snap.desktop(id64: 1)?.uuid, "a")
        XCTAssertNil(snap.desktop(id64: 7))
        XCTAssertNil(snap.desktop(id64: 99))
    }
}

final class LabelsTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private let d1 = Desktop(uuid: "a", id64: 1, display: "D1", number: 1)

    private var file: URL!

    override func setUp() {
        suite = "petal.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        file = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite!)/labels.json")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    // T-7
    func testRenameTrims() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: "  Design  ")
        XCTAssertEqual(labels.name(for: d1), "Design")
    }

    // T-8
    func testBlankRenameRestoresDefault() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: "Design")
        labels.rename("a", to: "   ")
        XCTAssertEqual(labels.name(for: d1), "Desktop 1")
    }

    // T-9
    func testRenameCapsLength() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: String(repeating: "x", count: 40))
        XCTAssertEqual(labels.name(for: d1).count, Labels.maxLength)
    }

    // T-10
    func testPersistsAcrossInstances() {
        let first = Labels(defaults: defaults, file: file)
        first.rename("a", to: "Mail")
        first.toggleColor("a", .teal)
        let second = Labels(defaults: defaults, file: file)
        XCTAssertEqual(second.name(for: d1), "Mail")
        XCTAssertEqual(second.color(for: "a"), .swatch(.teal))
    }

    // T-11
    func testPruneDropsMissingDesktops() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: "Keep")
        labels.rename("gone", to: "Old")
        labels.prune(keeping: ["a"])
        XCTAssertEqual(Set(labels.all.keys), ["a"])
        XCTAssertEqual(Set(Labels(defaults: defaults, file: file).all.keys), ["a"])
    }

    // T-12
    func testPruneWithNothingSeenKeepsEverything() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: "Keep")
        labels.prune(keeping: [])
        XCTAssertEqual(labels.name(for: d1), "Keep")
    }

    // T-13
    func testToggleColor() {
        let labels = Labels(defaults: defaults, file: file)
        labels.toggleColor("a", .pink)
        XCTAssertEqual(labels.color(for: "a"), .swatch(.pink))
        labels.toggleColor("a", .blue)
        XCTAssertEqual(labels.color(for: "a"), .swatch(.blue))
        labels.toggleColor("a", .blue)
        XCTAssertNil(labels.color(for: "a"))
    }

    // T-14
    func testEmptyEntryIsRemoved() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: "Name")
        labels.toggleColor("a", .red)
        labels.rename("a", to: "")
        labels.toggleColor("a", .red)
        XCTAssertTrue(labels.all.isEmpty)
    }

    // T-16
    func testCustomColorIsNormalizedAndPersists() {
        let labels = Labels(defaults: defaults, file: file)
        labels.setCustomColor("a", hex: "#ff8800")
        XCTAssertEqual(labels.color(for: "a"), .custom("#FF8800"))
        let tint = Labels(defaults: defaults, file: file).color(for: "a")
        XCTAssertEqual(tint, .custom("#FF8800"))
        XCTAssertEqual(tint?.rgb?.r, 255)
        XCTAssertEqual(tint?.rgb?.g, 136)
        XCTAssertEqual(tint?.rgb?.b, 0)
    }

    // T-17
    func testInvalidCustomColorIsRejected() {
        let labels = Labels(defaults: defaults, file: file)
        labels.toggleColor("a", .green)
        for bad in ["orange", "#12345", "#GGGGGG", "FF8800", ""] {
            labels.setCustomColor("a", hex: bad)
        }
        XCTAssertEqual(labels.color(for: "a"), .swatch(.green))
    }

    // T-18
    func testUnknownStoredColorKeepsTheName() {
        let json = #"{"a":{"name":"Mail","color":"ultraviolet"}}"#
        defaults.set(Data(json.utf8), forKey: "labels")
        let labels = Labels(defaults: defaults, file: file)
        XCTAssertEqual(labels.name(for: d1), "Mail")
        XCTAssertNil(labels.color(for: "a"))
    }

    // T-15
    func testParseAndNameIsFast() {
        let raw = (0..<2).map { d in
            display("D\(d)", current: "s\(d)-0", (0..<8).map { space(d * 8 + $0, "s\(d)-\($0)") })
        }
        let labels = Labels(defaults: defaults, file: file)
        for i in 0..<8 { labels.rename("s0-\(i)", to: "Name \(i)") }
        let start = DispatchTime.now()
        let snap = Spaces.parse(raw)
        let names = snap.desktops.map { labels.name(for: $0) }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        XCTAssertEqual(names.count, 16)
        XCTAssertLessThan(ms, 5)
    }
}

final class LabelStoreTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    private var file: URL!

    override func setUp() {
        suite = "petal.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        file = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite!)/labels.json")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    // T-19
    func testClearColorKeepsName() {
        let labels = Labels(defaults: defaults, file: file)
        labels.rename("a", to: "Mail")
        labels.setCustomColor("a", hex: "#336699")
        labels.clearColor("a")
        XCTAssertNil(labels.color(for: "a"))
        XCTAssertEqual(labels.all["a"]?.name, "Mail")
    }

    // T-20
    func testOldMenuOrderIsDropped() {
        defaults.set(["c", "a"], forKey: "order")
        _ = Labels(defaults: defaults, file: file)
        XCTAssertNil(defaults.object(forKey: "order"))
    }

    // T-29
    func testLegacyNamesMoveToTheFileAndStayInDefaults() {
        defaults.set(Data(#"{"a":{"name":"Mail","color":"teal"}}"#.utf8), forKey: "labels")
        _ = Labels(defaults: defaults, file: file)
        let fresh = Labels(defaults: UserDefaults(suiteName: suite + ".empty")!, file: file)
        XCTAssertEqual(fresh.all["a"]?.name, "Mail")
        XCTAssertEqual(fresh.color(for: "a"), .swatch(.teal))
        XCTAssertNotNil(defaults.data(forKey: "labels"))
    }

    // T-30
    func testReloadPicksUpTheCommandLineToolsWrite() throws {
        let labels = Labels(defaults: defaults, file: file)
        labels.setCustomColor("a", hex: "#336699")
        try Data(##"{"a":{"color":"#336699","name":"From CLI"}}"##.utf8).write(to: file, options: .atomic)
        XCTAssertTrue(labels.reload())
        XCTAssertEqual(labels.all["a"]?.name, "From CLI")
        XCTAssertFalse(labels.reload())
    }

    // T-31
    func testAChangeReadsTheFileFirst() throws {
        let labels = Labels(defaults: defaults, file: file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"b":{"name":"From CLI"}}"#.utf8).write(to: file, options: .atomic)
        labels.rename("a", to: "Mine")
        let back = Labels(defaults: defaults, file: file)
        XCTAssertEqual(back.all["b"]?.name, "From CLI")
        XCTAssertEqual(back.all["a"]?.name, "Mine")
    }

    // T-32
    func testUnreadableFileIsSetAsideNotOverwritten() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let labels = Labels(defaults: defaults, file: file)
        XCTAssertTrue(labels.all.isEmpty)
        let aside = file.deletingPathExtension().appendingPathExtension("unreadable.json")
        XCTAssertEqual(try String(contentsOf: aside, encoding: .utf8), "not json")
    }
}

final class SwitchingTests: XCTestCase {
    private let ctrl: UInt64 = 0x40000
    private let arrows: UInt64 = 0x840000

    private func display(_ id: String, current: String, _ uuids: [String], from start: Int) -> [String: Any] {
        ["Display Identifier": id, "Current Space": ["uuid": current],
         "Spaces": uuids.enumerated().map { ["id64": start + $0, "type": 0, "uuid": $1] as [String: Any] }]
    }

    private var defaults: SpaceShortcuts { SpaceShortcuts.parse(nil) }

    // T-23
    func testNoPlanForCurrentDesktop() {
        let snap = Spaces.parse([display("D1", current: "a", ["a", "b"], from: 1)])
        XCTAssertNil(Spaces.plan(to: snap.desktops[0], in: snap, shortcuts: defaults))
    }

    // T-24
    func testStepsCountFromThatDisplaysCurrentDesktop() {
        let snap = Spaces.parse([
            display("D1", current: "b", ["a", "b"], from: 1),
            display("D2", current: "c", ["c", "d", "e"], from: 10),
        ])
        let right = Shortcut(keyCode: 124, modifiers: arrows)
        let left = Shortcut(keyCode: 123, modifiers: arrows)
        XCTAssertEqual(Spaces.plan(to: snap.desktop(uuid: "e")!, in: snap, shortcuts: defaults), .press(right, times: 2))
        XCTAssertEqual(Spaces.plan(to: snap.desktop(uuid: "a")!, in: snap, shortcuts: defaults), .press(left, times: 1))
    }

    // T-25
    func testDirectShortcutOnOneDisplay() {
        let snap = Spaces.parse([display("D1", current: "a", ["a", "b", "c"], from: 1)])
        var shortcuts = defaults
        let three = Shortcut(keyCode: 20, modifiers: ctrl)
        shortcuts.desktops[3] = three
        XCTAssertEqual(Spaces.plan(to: snap.desktop(uuid: "c")!, in: snap, shortcuts: shortcuts), .press(three, times: 1))
    }

    // T-26
    func testTwoDisplaysFallBackToSteps() {
        let snap = Spaces.parse([
            display("D1", current: "a", ["a", "b", "c"], from: 1),
            display("D2", current: "x", ["x"], from: 10),
        ])
        var shortcuts = defaults
        shortcuts.desktops[3] = Shortcut(keyCode: 20, modifiers: ctrl)
        XCTAssertEqual(Spaces.plan(to: snap.desktop(uuid: "c")!, in: snap, shortcuts: shortcuts),
                       .press(Shortcut(keyCode: 124, modifiers: arrows), times: 2))
    }

    // T-27
    func testParseSymbolicHotKeys() {
        XCTAssertEqual(defaults.left, Shortcut(keyCode: 123, modifiers: arrows))
        XCTAssertEqual(defaults.right, Shortcut(keyCode: 124, modifiers: arrows))
        XCTAssertTrue(defaults.desktops.isEmpty)

        let parsed = SpaceShortcuts.parse([
            "79": ["enabled": false, "value": ["parameters": [65535, 123, 8650752], "type": "standard"]],
            "81": ["enabled": true, "value": ["parameters": [65535, 2, 1048576], "type": "standard"]],
            "120": ["enabled": 1, "value": ["parameters": [51, 20, 262144], "type": "standard"]],
            "121": ["enabled": 0, "value": ["parameters": [52, 21, 262144], "type": "standard"]],
        ])
        XCTAssertNil(parsed.left)
        XCTAssertEqual(parsed.right, Shortcut(keyCode: 2, modifiers: 1048576))
        XCTAssertEqual(parsed.desktops, [3: Shortcut(keyCode: 20, modifiers: 262144)])

        let snap = Spaces.parse([display("D1", current: "b", ["a", "b"], from: 1)])
        XCTAssertNil(Spaces.plan(to: snap.desktop(uuid: "a")!, in: snap, shortcuts: parsed))

        // Enabled with no key data (how macOS stores untouched defaults) means the default keys.
        let bare = SpaceShortcuts.parse(["79": ["enabled": true], "81": ["enabled": 1], "118": ["enabled": true]])
        XCTAssertEqual(bare.left, Shortcut(keyCode: 123, modifiers: arrows))
        XCTAssertEqual(bare.right, Shortcut(keyCode: 124, modifiers: arrows))
        XCTAssertEqual(bare.desktops[1], Shortcut(keyCode: 18, modifiers: ctrl))
    }
}

final class NameTransitionTests: XCTestCase {
    // T-28
    func testLoadAndClamp() {
        XCTAssertEqual(NameTransition.load("zoom"), .zoom)
        XCTAssertEqual(NameTransition.load("wobble"), .fade)
        XCTAssertEqual(NameTransition.load(nil), .fade)
        XCTAssertEqual(NameTransition.clampDuration(0), NameTransition.defaultDuration)
        XCTAssertEqual(NameTransition.clampDuration(0.5), 0.5)
        XCTAssertEqual(NameTransition.clampDuration(5), NameTransition.defaultDuration)
    }
}

final class NameStyleTests: XCTestCase {
    // T-34
    func testPositionLoadAndGrid() {
        XCTAssertEqual(NamePosition.load("bottomRight"), .bottomRight)
        XCTAssertEqual(NamePosition.load("middle"), .center)
        XCTAssertEqual(NamePosition.load(nil), .center)
        XCTAssertEqual(NamePosition.topRight.column, 2)
        XCTAssertEqual(NamePosition.topRight.row, 0)
        XCTAssertEqual(NamePosition.bottom.column, 1)
        XCTAssertEqual(NamePosition.bottom.row, 2)
    }

    // T-35
    func testFontLoadFallsBackWhenTheFontIsGone() {
        let available: Set<String> = ["Inter-Bold"]
        XCTAssertEqual(NameFont.load("serif", available: available), .serif)
        XCTAssertEqual(NameFont.load(NameFont.custom(postScriptName: "Inter-Bold").raw, available: available),
                       .custom(postScriptName: "Inter-Bold"))
        XCTAssertEqual(NameFont.load("font:Deleted-Bold", available: available), .rounded)
        XCTAssertEqual(NameFont.load("comic", available: available), .rounded)
        XCTAssertEqual(NameFont.load(nil, available: available), .rounded)
    }

    // T-36
    func testGoogleFontURLs() {
        XCTAssertEqual(GoogleFonts.cssURL(family: " Noto Sans Thai ", bold: true)?.absoluteString,
                       "https://fonts.googleapis.com/css2?family=Noto%20Sans%20Thai:wght@700")
        XCTAssertEqual(GoogleFonts.cssURL(family: "Lobster", bold: false)?.absoluteString,
                       "https://fonts.googleapis.com/css2?family=Lobster")
        XCTAssertEqual(GoogleFonts.cssURL(family: "Playfair Display", bold: false, text: "Playfair Display")?.absoluteString,
                       "https://fonts.googleapis.com/css2?family=Playfair%20Display&text=Playfair%20Display")
        XCTAssertNil(GoogleFonts.cssURL(family: "", bold: true))
        XCTAssertNil(GoogleFonts.cssURL(family: "Inter&display=x", bold: true))
        XCTAssertNil(GoogleFonts.cssURL(family: "../etc", bold: true))
        XCTAssertNil(GoogleFonts.cssURL(family: String(repeating: "a", count: 65), bold: true))

        let css = "@font-face { src: url(https://fonts.gstatic.com/s/inter/v1/x.ttf) format('truetype'); }"
        XCTAssertEqual(GoogleFonts.fontURL(css: css)?.absoluteString, "https://fonts.gstatic.com/s/inter/v1/x.ttf")
        XCTAssertNil(GoogleFonts.fontURL(css: "src: url(https://evil.example/x.ttf)"))
        XCTAssertNil(GoogleFonts.fontURL(css: "src: url(http://fonts.gstatic.com/x.ttf)"))
        XCTAssertNil(GoogleFonts.fontURL(css: "no font here"))
    }
}

final class GoogleCatalogTests: XCTestCase {
    private let sample = Data(#"""
        )]}'
        {"familyMetadataList":[
         {"family":"Roboto","category":"Sans Serif","popularity":2},
         {"family":"Inter","category":"Sans Serif","popularity":1},
         {"family":"Roboto Mono","category":"Monospace","popularity":9},
         {"family":"Noto Serif","category":"Serif","popularity":20},
         {"category":"Display","popularity":3},
         {"family":"Montserrat","category":"Sans Serif"}
        ]}
        """#.utf8)

    // T-37
    func testParseSkipsBadEntriesAndSortsByUse() {
        let families = GoogleFonts.parseCatalog(sample)
        XCTAssertEqual(families?.map(\.family), ["Inter", "Roboto", "Roboto Mono", "Noto Serif", "Montserrat"])
        XCTAssertNil(GoogleFonts.parseCatalog(Data("not json".utf8)))
        XCTAssertNil(GoogleFonts.parseCatalog(Data(#"{"other":1}"#.utf8)))
    }

    // T-38
    func testSearchPutsNamesThatStartWithTheQueryFirst() {
        let families = GoogleFonts.parseCatalog(sample)!
        XCTAssertEqual(GoogleFonts.search("mon", in: families).map(\.family), ["Montserrat", "Roboto Mono"])
        XCTAssertEqual(GoogleFonts.search("ïnter", in: families).map(\.family), ["Inter"])
        XCTAssertEqual(GoogleFonts.search("ROBO", in: families).map(\.family), ["Roboto", "Roboto Mono"])
        XCTAssertEqual(GoogleFonts.search("serif", in: families).map(\.family), ["Noto Serif"])
        XCTAssertEqual(GoogleFonts.search("  ", in: families, limit: 2).map(\.family), ["Inter", "Roboto"])
        XCTAssertTrue(GoogleFonts.search("zzz", in: families).isEmpty)
    }
}

final class UpdateTests: XCTestCase {
    private func v(_ s: String) -> Version { Version(s)! }

    // T-39
    func testVersionOrder() {
        XCTAssertLessThan(v("0.2.0-beta.1"), v("0.2.0-beta.2"))
        XCTAssertLessThan(v("0.2.0-beta.2"), v("0.2.0-beta.10"))
        XCTAssertLessThan(v("0.2.0-beta.9"), v("0.2.0"))
        XCTAssertLessThan(v("0.2.0"), v("v0.10.0"))
        XCTAssertLessThan(v("0.2.0-alpha"), v("0.2.0-beta"))
        XCTAssertEqual(v("v1.2"), v("1.2.0"))
        XCTAssertEqual(v("1.0.0+build7").description, "1.0.0")
        XCTAssertNil(Version("latest"))
        XCTAssertNil(Version("1.2.3.4"))
        XCTAssertNil(Version("1.-2.0"))
        XCTAssertNil(Version("1.2.0-"))
    }

    private let list = Data(#"""
        [
         {"tag_name":"v0.4.0","draft":true,"prerelease":false,"html_url":"https://github.com/daisy-technology/petal/releases/tag/v0.4.0","assets":[]},
         {"tag_name":"v0.3.0-beta.1","draft":false,"prerelease":true,"html_url":"https://github.com/daisy-technology/petal/releases/tag/v0.3.0-beta.1",
          "assets":[{"name":"Petal.zip","browser_download_url":"https://github.com/daisy-technology/petal/releases/download/v0.3.0-beta.1/Petal.zip"},
                    {"name":"Petal.zip.sha256","browser_download_url":"https://github.com/daisy-technology/petal/releases/download/v0.3.0-beta.1/Petal.zip.sha256"}]},
         {"tag_name":"v0.2.1","draft":false,"prerelease":false,"html_url":"https://github.com/daisy-technology/petal/releases/tag/v0.2.1","assets":[]},
         {"tag_name":"v9.0.0","draft":false,"prerelease":false,"html_url":"https://evil.example/petal","assets":[]},
         {"tag_name":"v0.2.0-beta.1","draft":false,"prerelease":true,"html_url":"https://github.com/daisy-technology/petal/releases/tag/v0.2.0-beta.1","assets":[]}
        ]
        """#.utf8)

    // T-40
    func testNewerRelease() {
        let beta = Updates.newer(than: v("0.2.0-beta.1"), in: list)
        XCTAssertEqual(beta?.version.description, "0.3.0-beta.1")
        XCTAssertEqual(beta?.download?.lastPathComponent, "Petal.zip")
        XCTAssertEqual(beta?.checksum?.lastPathComponent, "Petal.zip.sha256")
        let stable = Updates.newer(than: v("0.2.0"), in: list)
        XCTAssertEqual(stable?.version.description, "0.2.1")
        XCTAssertNil(stable?.download)
        XCTAssertNil(stable?.checksum)
        XCTAssertNil(Updates.newer(than: v("0.3.0"), in: list))
        XCTAssertNil(Updates.newer(than: v("0.2.0"), in: Data("{\"message\":\"rate limited\"}".utf8)))
    }

    // T-41
    func testChecksumListing() {
        let hash = String(repeating: "ab", count: 32)
        let listing = "\(hash.uppercased())  dist/Petal.zip\n\(String(repeating: "0", count: 64))  dist/petal-macos\n"
        XCTAssertEqual(Updates.sha256(of: "Petal.zip", in: listing), hash)
        XCTAssertEqual(Updates.sha256(of: "Petal.zip", in: "\(hash) *Petal.zip"), hash)
        XCTAssertNil(Updates.sha256(of: "Petal.zip", in: "\(hash)  dist/NotPetal.zip"))
        XCTAssertNil(Updates.sha256(of: "Petal.zip", in: "abc123  dist/Petal.zip"))
        XCTAssertNil(Updates.sha256(of: "Petal.zip", in: ""))
    }
}
