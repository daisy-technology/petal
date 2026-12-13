import AppKit
import PetalCore
import SwiftUI

/// Keeps one borderless, click-through window per Desktop: the colored edge, or
/// the Desktop's name drawn large on the wallpaper.
///
/// A window that can't join all Spaces stays on the Space it was first shown
/// on, so each Desktop gets its own window, created the first time that Desktop
/// is on screen. macOS has no public way to put a window on another Space.
@MainActor
final class OverlayController {
    private var windows: [String: (window: NSWindow, display: String)] = [:]

    private(set) var level: NSWindow.Level
    /// Called as the windows start coming up, so their content can play its own motion.
    var onRise: ((NameTransition, Double) -> Void)?

    init(level: NSWindow.Level) { self.level = level }

    /// Moves every window to `newLevel`. Going up, the name comes in with `transition`
    /// over `duration`; coming down it fades out in half that, then settles back.
    func move(to newLevel: NSWindow.Level, transition: NameTransition, duration: Double) {
        guard newLevel != level else { return }
        let rising = newLevel > level
        level = newLevel
        let all = windows.values.map(\.window)

        var style = transition
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, style == .zoom || style == .slide { style = .fade }
        if style == .none {
            all.forEach { $0.level = newLevel; $0.alphaValue = 1 }
            return
        }

        func settle(_ seconds: Double) {
            all.forEach { $0.level = newLevel }
            if rising { onRise?(style, seconds) }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = seconds
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                all.forEach { $0.animator().alphaValue = 1 }
            }
        }

        if rising {
            all.forEach { $0.alphaValue = 0 }
            settle(duration)
        } else {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = duration / 2
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                all.forEach { $0.animator().alphaValue = 0 }
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    // Mission Control may have opened again during the fade.
                    guard self?.level == newLevel else { return }
                    settle(duration / 2)
                }
            })
        }
    }

    /// `wanted` maps a Desktop's uuid to what its window shows; Desktops left out lose their window.
    func sync(_ wanted: [String: AnyView], current: [String: String]) {
        for (uuid, entry) in windows {
            guard let view = wanted[uuid] else {
                entry.window.orderOut(nil)
                windows[uuid] = nil
                continue
            }
            (entry.window.contentView as? NSHostingView<AnyView>)?.rootView = view
            if let screen = Self.screen(for: entry.display) {
                entry.window.setFrame(Self.frame(on: screen), display: true)
            }
        }

        for (display, uuid) in current where windows[uuid] == nil {
            guard let view = wanted[uuid], let screen = Self.screen(for: display) else { continue }
            windows[uuid] = (makeWindow(on: screen, view: view), display)
        }
    }

    private func makeWindow(on screen: NSScreen, view: AnyView) -> NSWindow {
        let window = NSWindow(contentRect: Self.frame(on: screen), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = level
        // .stationary keeps it in place in Mission Control, drawn with the desktop
        // instead of shown as a window tile.
        window.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        return window
    }

    /// The whole screen except the menu bar.
    private static func frame(on screen: NSScreen) -> NSRect {
        var rect = screen.frame
        rect.size.height = screen.visibleFrame.maxY - rect.minY
        return rect
    }

    /// Matches the display UUID that SkyLight reports to an NSScreen.
    static func screen(for display: String) -> NSScreen? {
        let match = NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue()
            else { return false }
            return CFUUIDCreateString(nil, uuid) as String == display
        }
        // "Main" shows up when Displays have separate Spaces is off.
        return match ?? NSScreen.screens.first
    }
}

/// Tells when Mission Control is open. There's no API for it, but while it is,
/// the Dock shows a full-screen window at layer 20, and at no other time.
@MainActor
final class MissionControlWatcher {
    private var timer: Timer?
    private(set) var isOpen = false

    init(onChange: @escaping @MainActor (Bool) -> Void) {
        // ponytail: polls about 7 times a second; CGWindowList is cheap and there's no notification to use instead.
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let open = Self.dockCoversScreen()
                if open != self.isOpen {
                    self.isOpen = open
                    onChange(open)
                }
            }
        }
    }

    private static func dockCoversScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { window in
            guard window[kCGWindowOwnerName as String] as? String == "Dock",
                  window[kCGWindowLayer as String] as? Int == 20,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat]
            else { return false }
            return (bounds["Height"] ?? 0) >= 400
        }
    }
}

/// Covers each "Desktop N" label in Mission Control's bar with the Desktop's Petal name.
/// macOS has no API to rename them, so this reads where the labels are through
/// Accessibility while Mission Control is open and lays a click-through pill on each.
/// Needs Accessibility access, which Petal already asks for to switch Desktops;
/// without it the labels stay as they are.
@MainActor
final class MissionControlLabels {
    var snapshot = SpacesSnapshot()
    var names: [String: (name: String, color: Color?)] = [:]
    private var windows: [NSWindow] = []
    private var timer: Timer?

    func start() {
        guard AXIsProcessTrusted(), timer == nil else { return }
        update()
        // The bar grows when the pointer reaches it and the labels move, so follow them.
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        windows.forEach(Self.fadeOut)
        targets = [:]
    }

    private var targets: [ObjectIdentifier: NSPoint] = [:]

    /// Fades in where it first appears; after that glides to wherever the label moved,
    /// starting from where it is now, so a move that's still running is simply redirected.
    private func place(_ window: NSWindow, at origin: NSPoint) {
        let id = ObjectIdentifier(window)
        guard targets[id] != origin else { return }
        let appearing = targets[id] == nil
        targets[id] = origin
        if appearing || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.setFrameOrigin(origin)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = Self.settle
                window.animator().setFrameOrigin(origin)
            }
        }
        if appearing {
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        }
    }

    /// Eases out without overshoot, close to a critically damped spring.
    private static let settle = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)

    private static func fadeOut(_ window: NSWindow) {
        guard window.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { if window.alphaValue == 0 { window.orderOut(nil) } }
        })
    }

    private func update() {
        var used = 0
        for labels in Self.readBars() {
            guard let first = labels.first,
                  let display = snapshot.bar.keys.first(where: { OverlayController.screen(for: $0)?.frame.contains(first) == true }),
                  let desktops = snapshot.barDesktops(on: display, labels: labels.count)
            else { continue }
            for (index, (center, desktop)) in zip(labels, desktops).enumerated() {
                guard let desktop, let label = names[desktop.uuid] else { continue }
                // As wide as the gap to the nearest label, so neighbours never overlap.
                let gaps = [index > 0 ? center.x - labels[index - 1].x : nil,
                            index + 1 < labels.count ? labels[index + 1].x - center.x : nil].compactMap { $0 }
                // 2 pt short of the next label: wide enough to hide Mission Control's own highlight.
                let width = min(gaps.min() ?? Self.size.width, Self.size.width) - 2
                if used == windows.count { windows.append(Self.makeWindow()) }
                let window = windows[used]
                (window.contentView as? NSHostingView<BarLabel>)?.rootView = BarLabel(name: label.name, color: label.color, width: width,
                                                                                         isCurrent: snapshot.current[display] == desktop.uuid)
                place(window, at: NSPoint(x: center.x - Self.size.width / 2, y: center.y - Self.size.height / 2))
                used += 1
            }
        }
        for window in windows[used...] where targets.removeValue(forKey: ObjectIdentifier(window)) != nil {
            Self.fadeOut(window)
        }
    }

    private static let size = NSSize(width: 240, height: 32)

    private static func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: BarLabel(name: "", color: nil, width: 0, isCurrent: false))
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    /// Each bar's label centers, left to right, in screen coordinates (origin bottom left).
    /// Mission Control moved from the Dock to WindowManager in macOS 27; only that layout is read.
    private static func readBars() -> [[NSPoint]] {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first?.processIdentifier,
              let top = NSScreen.screens.first?.frame.maxY
        else { return [] }
        var bars: [[NSPoint]] = []
        func walk(_ element: AXUIElement, depth: Int) {
            let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            if attribute(element, kAXRoleAttribute) as? String == kAXListRole {
                let titled = children.filter { attribute($0, kAXTitleAttribute) as? String != nil }
                // shortcut: the label's highlight is centered 52 pt below the AX position (74 × 24 pt for
                // "Desktop"), measured on macOS 27.3; re-measure if the bar's layout changes.
                let centers = titled.compactMap(position).map { NSPoint(x: $0.x, y: top - ($0.y + 52)) }
                if !centers.isEmpty { bars.append(centers) }
                return
            }
            if depth < 4 { children.forEach { walk($0, depth: depth + 1) } }
        }
        walk(AXUIElementCreateApplication(pid), depth: 0)
        return bars
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func position(_ element: AXUIElement) -> CGPoint? {
        guard let value = attribute(element, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }
}

/// A Petal name drawn over one of Mission Control's labels, wide enough to hide it.
struct BarLabel: View {
    let name: String
    let color: Color?
    let width: CGFloat
    /// Mission Control highlights the Desktop you're on; keep that visible.
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 8, height: 8) }
            Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .frame(width: max(width, 0), height: 28)
        .animation(Metrics.spring, value: width)
        // Opaque, so the "Desktop N" underneath doesn't show through.
        .background(Color(white: isCurrent ? 0.42 : 0.18), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// A note at the bottom of the screen while Mission Control is open for reordering.
@MainActor
final class MissionControlTip {
    private var window: NSWindow?

    func show() {
        hide()
        guard let screen = NSScreen.main else { return }
        let size = NSSize(width: 520, height: 64)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 120,
                           width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.level = .floating
        window.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenNone]
        let host = NSHostingView(rootView: TipView())
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        // In case Mission Control never opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak window] in
            if let window, self?.window === window { self?.hide() }
        }
    }

    func hide() {
        window?.orderOut(nil)
        window = nil
    }
}

/// The Desktop's name in the middle of the screen for a moment after a switch.
/// One window that joins every Space, reused for each switch. It grows in from 94%
/// and goes back out the same way; switching again while it shows just swaps the name.
@MainActor
final class SwitchHUD {
    private var window: NSWindow?
    private let state = HUDState()
    private var hide: DispatchWorkItem?

    func show(_ name: String, color: NSColor?) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let size = NSSize(width: 480, height: 120)
        let window = self.window ?? makeWindow()
        window.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                               width: size.width, height: size.height), display: false)
        window.orderFrontRegardless()

        let change = { self.state.name = name; self.state.color = color.map(Color.init(nsColor:)) }
        if state.visible { withAnimation(.easeOut(duration: 0.15), change) } else { change() }
        withAnimation(Metrics.spring) { state.visible = true }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: name, .priority: NSAccessibilityPriorityLevel.medium.rawValue])

        hide?.cancel()
        let out = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(.easeIn(duration: 0.2)) { self.state.visible = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                if self?.state.visible == false { self?.window?.orderOut(nil) }
            }
        }
        hide = out
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: out)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: HUDView(state: state))
        host.sizingOptions = []
        window.contentView = host
        self.window = window
        return window
    }
}

@MainActor
final class HUDState: ObservableObject {
    @Published var name = ""
    @Published var color: Color?
    @Published var visible = false
}

struct HUDView: View {
    @ObservedObject var state: HUDState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(state.color ?? .secondary).frame(width: 14, height: 14)
            Text(state.name)
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .tracking(-0.4)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        .opacity(state.visible ? 1 : 0)
        // Reduce Motion: fade only.
        .scaleEffect(state.visible || reduceMotion ? 1 : 0.94)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TipView: View {
    var body: some View {
        Label("Drag a Desktop in the bar at the top to move it. Petal’s list follows.", systemImage: "arrow.up")
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension NSWindow.Level {
    /// On the wallpaper, under the desktop icons and every window.
    static let wallpaper = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) + 1)
}

/// A thin frame around a colored Desktop.
struct EdgeOverlay: View {
    let color: Color
    var body: some View {
        Rectangle().strokeBorder(color, lineWidth: 4).ignoresSafeArea()
    }
}

/// The Desktop's name, large and faint, so Mission Control shows which Desktop is which.
/// Drives Zoom and Slide inside every name view at once.
@MainActor
final class NameStage: ObservableObject {
    @Published private(set) var settled = true
    private(set) var style = NameTransition.fade

    /// Jumps to the start pose, then eases into place over `duration`.
    func play(_ style: NameTransition, duration: Double) {
        self.style = style
        var start = Transaction()
        start.disablesAnimations = true
        withTransaction(start) { settled = false }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: duration)) { self.settled = true }
        }
    }
}

struct NameOverlay: View {
    /// Point sizes the menu's slider moves between.
    static let sizes: ClosedRange<Double> = 60...320
    static let defaultSize = 160.0

    let name: String
    let color: Color?
    let size: Double
    let font: NameFont
    let position: NamePosition
    @ObservedObject var stage: NameStage

    var body: some View {
        Text(name)
            .font(font.font(size: size))
            .lineLimit(1)
            .minimumScaleFactor(0.2)
            .foregroundStyle((color ?? .white).opacity(0.65))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 2)
            // Zoom grows it from 92%; Slide lifts it 40 pt into place.
            .scaleEffect(stage.settled || stage.style != .zoom ? 1 : 0.92, anchor: position.unitPoint)
            .offset(y: stage.settled || stage.style != .slide ? 0 : 40)
            .padding(.horizontal, 80)
            .padding(.vertical, 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: position.alignment)
    }
}

extension NamePosition {
    var alignment: Alignment {
        [Alignment.topLeading, .top, .topTrailing, .leading, .center, .trailing, .bottomLeading, .bottom, .bottomTrailing][row * 3 + column]
    }

    var unitPoint: UnitPoint {
        UnitPoint(x: Double(column) / 2, y: Double(row) / 2)
    }
}
