import AppKit
import PetalCore
import ServiceManagement
import SwiftUI

extension Swatch {
    var nsColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .pink: .systemPink
        }
    }

    var color: Color { Color(nsColor: nsColor) }
}

extension Tint {
    /// Saturation and brightness of colors picked on the hue strip.
    static let stripSaturation = 0.75
    static let stripBrightness = 0.95

    var nsColor: NSColor {
        switch self {
        case .swatch(let swatch):
            return swatch.nsColor
        case .custom:
            let c = rgb ?? (0, 0, 0)
            return NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    /// Where this color sits on the hue strip (0...1).
    var hue: Double { Double(nsColor.usingColorSpace(.sRGB)?.hueComponent ?? 0) }

    static func hex(hue: Double) -> String {
        let c = NSColor(hue: hue, saturation: stripSaturation, brightness: stripBrightness, alpha: 1)
            .usingColorSpace(.sRGB)!
        func byte(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var snapshot = SpacesSnapshot()
    @Published private(set) var activeID = 0
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// Set after a click to switch was refused for lack of Accessibility access.
    @Published private(set) var needsAccessibility = false
    /// Set when the Mission Control shortcut Petal needs is turned off.
    @Published private(set) var shortcutOff = false
    @Published var showEdge: Bool {
        didSet {
            UserDefaults.standard.set(showEdge, forKey: "showEdge")
            syncOverlays()
        }
    }
    @Published var showName: Bool {
        didSet {
            UserDefaults.standard.set(showName, forKey: "showName")
            syncOverlays()
        }
    }

    /// Also bring the name in front of the windows while the ⌘-Tab switcher is held.
    @Published var nameInAppSwitcher: Bool {
        didSet {
            UserDefaults.standard.set(nameInAppSwitcher, forKey: "nameInAppSwitcher")
            placeNames()
        }
    }

    /// Cover Mission Control's "Desktop N" labels with the names. Needs Accessibility to find them.
    @Published var showBarLabels: Bool {
        didSet { UserDefaults.standard.set(showBarLabels, forKey: "showBarLabels") }
    }
    @Published private(set) var accessibilityOn = AXIsProcessTrusted()

    enum UpdateState: Equatable { case idle, checking, upToDate, available(Updates.Release), installing, failed }
    @Published private(set) var update = UpdateState.idle
    /// Asks GitHub once a day whether a newer Petal is out.
    @Published var checkUpdatesAutomatically: Bool {
        didSet {
            UserDefaults.standard.set(checkUpdatesAutomatically, forKey: "checkUpdatesAutomatically")
            checkIfDue()
        }
    }
    /// The full version, beta suffix included, which `package.sh` stamps as PetalVersion.
    static let version = (Bundle.main.object(forInfoDictionaryKey: "PetalVersion") as? String)
        ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    private var updateTimer: Timer?
    let googleFonts = GoogleCatalog()

    @Published var nameSize: Double {
        didSet {
            UserDefaults.standard.set(nameSize, forKey: "nameSize")
            syncOverlays()
        }
    }
    @Published var nameFont: NameFont {
        didSet {
            UserDefaults.standard.set(nameFont.raw, forKey: "nameFont")
            syncOverlays()
            playTransitionPreview()
        }
    }
    @Published var namePosition: NamePosition {
        didSet {
            UserDefaults.standard.set(namePosition.rawValue, forKey: "namePosition")
            syncOverlays()
            playTransitionPreview()
        }
    }
    /// Fonts imported or downloaded, registered for Petal at launch.
    @Published private(set) var addedFonts: [FontLibrary.Added] = []
    /// What happened to the last font being added: nil, "Downloading…", or why it failed.
    @Published private(set) var fontStatus: String?
    @Published var nameTransition: NameTransition {
        didSet { UserDefaults.standard.set(nameTransition.rawValue, forKey: "nameTransition") }
    }
    @Published var nameTransitionDuration: Double {
        didSet { UserDefaults.standard.set(nameTransitionDuration, forKey: "nameTransitionDuration") }
    }
    private var previewEnd: DispatchWorkItem?
    private var settleRead: DispatchWorkItem?
    private let stage = NameStage()
    private let tip = MissionControlTip()
    private let barLabels = MissionControlLabels()
    private var labelsWatch: DispatchSourceFileSystemObject?
    /// True while the size slider is held: the name comes in front of the windows so you see it change.
    private var previewingName = false

    let labels = Labels()
    private let edges = OverlayController(level: .floating)
    private let names = OverlayController(level: .wallpaper)
    private var missionControl: MissionControlWatcher?
    private var observers: [NSObjectProtocol] = []

    init() {
        // Two copies draw every name twice. The newest launch stays, so opening an
        // updated Petal replaces the one already running.
        if let id = Bundle.main.bundleIdentifier {
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: id) where other != .current {
                other.terminate()
            }
        }
        showEdge = UserDefaults.standard.object(forKey: "showEdge") as? Bool ?? true
        showName = UserDefaults.standard.object(forKey: "showName") as? Bool ?? true
        nameInAppSwitcher = UserDefaults.standard.bool(forKey: "nameInAppSwitcher")
        showBarLabels = UserDefaults.standard.object(forKey: "showBarLabels") as? Bool ?? true
        checkUpdatesAutomatically = UserDefaults.standard.object(forKey: "checkUpdatesAutomatically") as? Bool ?? true
        let size = UserDefaults.standard.double(forKey: "nameSize")
        nameSize = NameOverlay.sizes.contains(size) ? size : NameOverlay.defaultSize
        let fonts = FontLibrary.loadAll()
        addedFonts = fonts
        nameFont = NameFont.load(UserDefaults.standard.string(forKey: "nameFont"), available: Set(fonts.map(\.postScriptName)))
        namePosition = NamePosition.load(UserDefaults.standard.string(forKey: "namePosition"))
        nameTransition = NameTransition.load(UserDefaults.standard.string(forKey: "nameTransition"))
        nameTransitionDuration = NameTransition.clampDuration(UserDefaults.standard.double(forKey: "nameTransitionDuration"))
        let onChange: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSettling() }
        }
        observers = [
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: onChange),
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: onChange),
        ]
        // On the wallpaper the name hides behind big windows; while Mission Control
        // is open it sits above them, so every Desktop shows which one it is.
        names.onRise = { [stage] style, seconds in stage.play(style, duration: seconds) }
        missionControl = MissionControlWatcher { [weak self] open in
            guard let self else { return }
            self.placeNames()
            if open, self.showBarLabels { self.barLabels.start() } else { self.barLabels.stop() }
            if !open {
                self.tip.hide()
                // Desktops may have been dragged into a new order, or closed.
                self.refreshSettling()
            }
        }
        refresh()
        watchLabels()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        checkIfDue()
    }

    private func checkIfDue() {
        guard checkUpdatesAutomatically else { return }
        let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > 24 * 3600 { checkForUpdates() }
    }

    /// Asks GitHub's release list for anything newer than this build. A build with no
    /// version (run from `swift build`) has nothing to compare and stays quiet.
    func checkForUpdates() {
        guard update != .checking, update != .installing, let current = Self.version.flatMap(Version.init) else { return }
        update = .checking
        Task {
            var request = URLRequest(url: Updates.releasesURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200
            else { update = .failed; return }
            UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
            update = Updates.newer(than: current, in: data).map { .available($0) } ?? .upToDate
        }
    }

    /// Downloads the new Petal.zip, installs it over this copy and reopens Petal; the new copy
    /// quits this one on launch. If anything fails, the download opens in the browser as before.
    func installUpdate() {
        guard case .available(let release) = update else { return }
        guard let zip = release.download, let sums = release.checksum,
              let bundleID = Bundle.main.bundleIdentifier
        else { NSWorkspace.shared.open(release.download ?? release.page); return }
        update = .installing
        let app = Bundle.main.bundleURL
        Task {
            do {
                let session = URLSession(configuration: .ephemeral)
                let (listing, sumsResponse) = try await session.data(from: sums)
                guard (sumsResponse as? HTTPURLResponse)?.statusCode == 200,
                      let expected = Updates.sha256(of: "Petal.zip", in: String(decoding: listing, as: UTF8.self))
                else { throw Installer.Failure.checksum }
                let (file, zipResponse) = try await session.download(from: zip)
                defer { try? FileManager.default.removeItem(at: file) }
                guard (zipResponse as? HTTPURLResponse)?.statusCode == 200 else { throw Installer.Failure.checksum }
                try await Task.detached { try Installer.install(zip: file, sha256: expected, bundleID: bundleID, over: app) }.value
                let relaunch = NSWorkspace.OpenConfiguration()
                relaunch.createsNewApplicationInstance = true
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: relaunch)
            } catch {
                NSLog("Petal: update failed: \(error)")
                update = .available(release)
                NSWorkspace.shared.open(zip)
            }
        }
    }

    /// The `petal` command line tool writes the same file; follow it live.
    /// Watches the folder because the file is replaced, not edited, on every save.
    private func watchLabels() {
        let folder = labels.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.labels.reload() else { return }
                self.objectWillChange.send()
                self.syncOverlays()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        labelsWatch = source
    }

    var active: Desktop? { snapshot.desktop(id64: activeID) }
    var title: String { active.map(labels.name(for:)) ?? "Desktop" }
    var activeColor: Tint? { active.flatMap { labels.color(for: $0.uuid) } }

    /// Desktops grouped by display, in Mission Control order.
    var displays: [(id: String, desktops: [Desktop])] {
        var order: [String] = []
        var groups: [String: [Desktop]] = [:]
        for desktop in snapshot.desktops {
            if groups[desktop.display] == nil { order.append(desktop.display) }
            groups[desktop.display, default: []].append(desktop)
        }
        return order.map { ($0, groups[$0]!) }
    }

    func refresh() {
        let read = SkyLight.read()
        snapshot = read.snapshot
        activeID = read.activeID
        labels.prune(keeping: Set(snapshot.desktops.map(\.uuid)))
        syncOverlays()
    }

    /// Reads now and again a moment later. A closed Desktop's name window is moved
    /// onto the one you're on, and the Dock can still list the closed Desktop for a
    /// beat after Mission Control closes, so a single read would keep that window.
    private func refreshSettling() {
        refresh()
        settleRead?.cancel()
        let again = DispatchWorkItem { [weak self] in self?.settle(step: 0) }
        settleRead = again
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleSteps[0], execute: again)
    }

    /// The Dock updates its Space list a beat after a switch, a new Desktop's even later.
    /// Re-reading at these moments puts a new Desktop's name and edge up within about
    /// 0.1 s of the list catching up, where one read after 1 s left it bare for that second.
    private static let settleSteps: [TimeInterval] = [0.08, 0.15, 0.25, 0.4, 0.6, 1.0]

    private func settle(step: Int) {
        guard settleRead?.isCancelled == false else { return }
        refresh()
        let next = step + 1
        guard next < Self.settleSteps.count else { return }
        let again = DispatchWorkItem { [weak self] in self?.settle(step: next) }
        settleRead = again
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleSteps[next] - Self.settleSteps[step], execute: again)
    }

    func rename(_ desktop: Desktop, to name: String) {
        objectWillChange.send()
        labels.rename(desktop.uuid, to: name)
        syncOverlays()
    }

    func toggleColor(_ desktop: Desktop, _ swatch: Swatch) {
        objectWillChange.send()
        labels.toggleColor(desktop.uuid, swatch)
        colorChosen(desktop)
    }

    /// A color only shows on screen through the edge, so choosing one turns the edge on.
    private func colorChosen(_ desktop: Desktop) {
        if labels.color(for: desktop.uuid) != nil, !showEdge { showEdge = true } else { syncOverlays() }
    }

    func clearColor(_ desktop: Desktop) {
        objectWillChange.send()
        labels.clearColor(desktop.uuid)
        syncOverlays()
    }

    /// macOS has no way for an app to move a Desktop, so Petal opens Mission Control
    /// with a tip; you drag the Desktop in its top bar and Petal's list follows when it closes.
    func reorderInMissionControl() {
        tip.show()
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
    }

    /// Starts switching to `desktop`. Returns true when the menu should close.
    func switchTo(_ desktop: Desktop) -> Bool {
        refresh()
        guard let target = snapshot.desktop(uuid: desktop.uuid) else { return false }
        if snapshot.current[target.display] == target.uuid { return true }
        guard let plan = Spaces.plan(to: target, in: snapshot, shortcuts: Switcher.shortcuts) else {
            shortcutOff = true
            return false
        }
        // Ask macOS for Accessibility only the first time; after that, point to Settings.
        guard Switcher.isTrusted(prompt: !needsAccessibility) else {
            needsAccessibility = true
            return false
        }
        needsAccessibility = false
        shortcutOff = false
        // Let the menu close before the keys go out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Switcher.run(plan) }
        return true
    }

    func recheckAccess() {
        accessibilityOn = Switcher.isTrusted(prompt: false)
        if needsAccessibility, accessibilityOn { needsAccessibility = false }
    }

    /// Turning the labels on without Accessibility asks macOS for it (macOS shows its dialog once).
    func setBarLabels(_ on: Bool) {
        showBarLabels = on
        if on, !accessibilityOn { accessibilityOn = Switcher.isTrusted(prompt: true) }
    }

    func setCustomColor(_ desktop: Desktop, hue: Double) {
        objectWillChange.send()
        labels.setCustomColor(desktop.uuid, hex: Tint.hex(hue: hue))
        colorChosen(desktop)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Petal: launch at login failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// The Google family being downloaded, so its row can show progress.
    @Published private(set) var downloadingFamily: String?

    func addGoogleFont(_ family: String) {
        guard downloadingFamily == nil else { return }
        fontStatus = nil
        downloadingFamily = family
        Task {
            defer { downloadingFamily = nil }
            do {
                use(try await FontLibrary.addGoogle(family: family))
            } catch {
                fontStatus = error.localizedDescription
            }
        }
    }

    /// Opens a file picker for a .ttf, .otf or .ttc. The menu closes while it's open.
    func importFont() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.font]
        panel.message = "Choose a font for your Desktop names"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            use(try FontLibrary.importFile(url))
        } catch {
            fontStatus = error.localizedDescription
        }
    }

    private func use(_ font: FontLibrary.Added) {
        fontStatus = nil
        if !addedFonts.contains(font) {
            addedFonts.append(font)
            addedFonts.sort { $0.family.localizedStandardCompare($1.family) == .orderedAscending }
        }
        nameFont = .custom(postScriptName: font.postScriptName)
    }

    func clearFontStatus() { fontStatus = nil }

    func previewName(_ on: Bool) {
        previewEnd?.cancel()
        previewingName = on
        placeNames()
    }

    /// Plays the chosen transition once: the name comes in front, holds, then goes back.
    func playTransitionPreview() {
        previewEnd?.cancel()
        previewingName = false
        placeNames()
        // Let it settle on the wallpaper before it rises again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.previewName(true)
            let end = DispatchWorkItem { [weak self] in self?.previewName(false) }
            self.previewEnd = end
            DispatchQueue.main.asyncAfter(deadline: .now() + self.nameTransitionDuration + 0.8, execute: end)
        }
    }

    private func placeNames() {
        let overview = missionControl.map { $0.isOpen && (nameInAppSwitcher || !$0.isAppSwitcher) } ?? false
        names.move(to: previewingName || overview ? .floating : .wallpaper,
                   transition: nameTransition, duration: nameTransitionDuration)
    }

    private func syncOverlays() {
        var edge: [String: AnyView] = [:]
        var name: [String: AnyView] = [:]
        for desktop in snapshot.desktops {
            let tint = labels.color(for: desktop.uuid)
            if showEdge, let tint { edge[desktop.uuid] = AnyView(EdgeOverlay(color: tint.color)) }
            if showName { name[desktop.uuid] = AnyView(NameOverlay(name: labels.name(for: desktop), color: tint?.color, size: nameSize,
                                                                     font: nameFont, position: namePosition, stage: stage)) }
        }
        barLabels.snapshot = snapshot
        barLabels.names = Dictionary(uniqueKeysWithValues: snapshot.desktops.map {
            ($0.uuid, (labels.name(for: $0), labels.color(for: $0.uuid)?.color))
        })
        edges.sync(edge, current: snapshot.current)
        names.sync(name, current: snapshot.current)
    }
}
