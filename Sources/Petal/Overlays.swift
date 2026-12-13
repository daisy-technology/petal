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
    private static func screen(for display: String) -> NSScreen? {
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
/// One window that joins every Space, reused for each switch.
@MainActor
final class SwitchHUD {
    private var window: NSWindow?
    private var hide: DispatchWorkItem?

    func show(_ name: String, color: NSColor?) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let size = NSSize(width: 480, height: 120)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
                           width: size.width, height: size.height)
        let window = self.window ?? makeWindow()
        (window.contentView as? NSHostingView<HUDView>)?.rootView = HUDView(name: name, color: color.map(Color.init(nsColor:)))
        window.setFrame(frame, display: true)
        window.alphaValue = 1
        window.orderFrontRegardless()
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: name, .priority: NSAccessibilityPriorityLevel.medium.rawValue])

        hide?.cancel()
        let fade = DispatchWorkItem { [weak window] in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                window?.animator().alphaValue = 0
            }
        }
        hide = fade
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: fade)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: HUDView(name: "", color: nil))
        host.sizingOptions = []
        window.contentView = host
        self.window = window
        return window
    }
}

struct HUDView: View {
    let name: String
    let color: Color?

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color ?? .secondary).frame(width: 14, height: 14)
            Text(name).font(.system(size: 34, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.4)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
    @ObservedObject var stage: NameStage

    var body: some View {
        Text(name)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.2)
            .foregroundStyle((color ?? .white).opacity(0.65))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 2)
            .padding(.horizontal, 80)
            // Zoom grows it from 92%; Slide lifts it 40 pt into place.
            .scaleEffect(stage.settled || stage.style != .zoom ? 1 : 0.92)
            .offset(y: stage.settled || stage.style != .slide ? 0 : 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
