import AppKit
import PetalCore
import SwiftUI

@main
struct PetalApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(nsImage: Self.flower(model.activeColor))
            Text(model.title)
        }
        .menuBarExtraStyle(.window)
    }

    /// The flower takes the Desktop's color; with no color it follows the menu bar like any template icon.
    static func flower(_ tint: Tint?) -> NSImage {
        var config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        if let tint { config = config.applying(.init(paletteColors: [tint.nsColor])) }
        let image = NSImage(systemSymbolName: "camera.macro", accessibilityDescription: "Petal")!
            .withSymbolConfiguration(config)!
        image.isTemplate = tint == nil
        return image
    }
}

enum Metrics {
    static let rowHeight: CGFloat = 30
    static let inset: CGFloat = 8
    /// Critically damped: rows settle without bouncing (apple-design default).
    static let spring = Animation.spring(response: 0.3, dampingFraction: 1)
}

struct MenuView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picking: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BrandHeader(model: model)
            Divider().padding(.bottom, 4)
            ForEach(Array(model.displays.enumerated()), id: \.element.id) { index, display in
                if model.displays.count > 1 {
                    Text("Display \(index + 1)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Metrics.inset)
                        .padding(.top, index == 0 ? 4 : 12)
                        .padding(.bottom, 4)
                }
                DesktopList(model: model, desktops: display.desktops, picking: $picking,
                            onSwitch: { desktop in if model.switchTo(desktop) { dismiss() } },
                            onHold: {
                                dismiss()
                                model.reorderInMissionControl()
                            })
            }
            if model.snapshot.desktops.isEmpty {
                Text("Couldn’t read your Desktops.")
                    .foregroundStyle(.secondary)
                    .padding(Metrics.inset)
            }

            if model.needsAccessibility {
                Notice(text: "Petal needs Accessibility access to switch Desktops. Turn on Petal in Settings, then click again.",
                       action: "Open Accessibility Settings", perform: Switcher.openAccessibilitySettings)
            } else if model.shortcutOff {
                Notice(text: "Turn on “Move left a space” and “Move right a space” in Keyboard Shortcuts → Mission Control.",
                       action: "Open Keyboard Settings", perform: Switcher.openKeyboardShortcuts)
            }

            Divider().padding(.vertical, 6)

            SectionHeader(title: "Desktop name")
            SettingRow(title: "On the wallpaper", isOn: $model.showName.animation(Metrics.spring))
            if model.showName {
                VStack(spacing: 0) {
                    LabeledRow(title: "Size") {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: $model.nameSize, in: NameOverlay.sizes) { editing in
                            model.previewName(editing)
                        }
                        .controlSize(.mini)
                        .accessibilityLabel("Name size")
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                    }
                    .help("Hold the slider to preview the name over your windows.")

                    SettingRow(title: "Show name while ⌘-Tab", isOn: $model.nameInAppSwitcher)
                        .help("Off: the name comes over your windows only in Mission Control.")

                    FontRow(model: model, onImport: {
                        dismiss()
                        model.importFont()
                    })

                    HStack(alignment: .top, spacing: 8) {
                        Text("Position").foregroundStyle(.secondary).frame(width: 66, alignment: .leading)
                            .padding(.top, 4)
                        PositionPicker(position: $model.namePosition, name: model.title,
                                       font: model.nameFont, color: model.activeColor?.color)
                    }
                    .padding(.horizontal, Metrics.inset)
                    .padding(.vertical, 4)

                    LabeledRow(title: "Transition") {
                        Spacer()
                        Picker("Transition", selection: $model.nameTransition.animation(Metrics.spring)) {
                            ForEach(NameTransition.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .fixedSize()
                    }
                    .onChange(of: model.nameTransition) { _, _ in model.playTransitionPreview() }

                    if model.nameTransition != .none {
                        LabeledRow(title: "Duration") {
                            // No step: a stepped Slider draws a tick for every stop.
                            Slider(value: Binding(get: { model.nameTransitionDuration },
                                                  set: { model.nameTransitionDuration = ($0 * 20).rounded() / 20 }),
                                   in: NameTransition.durations) { editing in
                                if !editing { model.playTransitionPreview() }
                            }
                            .controlSize(.mini)
                            .accessibilityLabel("Transition duration")
                            Text(String(format: "%.2f s", model.nameTransitionDuration))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                        .transition(.opacity)
                    }
                }
                .padding(.vertical, 2)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, Metrics.inset - 4)
                .padding(.bottom, 4)
                .transition(.opacity)
            }
            SettingRow(title: "Mission Control labels", isOn: Binding(
                get: { model.showBarLabels },
                set: { model.setBarLabels($0) }))
                .help("Covers Mission Control's “Desktop 1, 2…” with your names.")
            if model.showBarLabels && !model.accessibilityOn {
                HStack(spacing: 4) {
                    Text("Needs Accessibility access.").foregroundStyle(.secondary)
                    Button("Open Settings", action: Switcher.openAccessibilitySettings).buttonStyle(.link)
                }
                .font(.caption)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, 4)
            }

            Divider().padding(.vertical, 6)

            SectionHeader(title: "General")
            SettingRow(title: "Color edge", isOn: $model.showEdge)
            SettingRow(title: "Launch at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }))
            SettingRow(title: "Check for updates daily", isOn: $model.checkUpdatesAutomatically)
            MenuButton(title: "Check for Updates", shortcut: updateStatus, action: model.checkForUpdates)
                .disabled(AppModel.version == nil)

            Divider().padding(.vertical, 6)

            Text("Click to switch, double-click to rename, hold to move it in Mission Control.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, 4)
            MenuButton(title: "Quit Petal", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(6)
        .frame(width: 280)
        .fixedSize(horizontal: false, vertical: true)
        .background(FitWindow())
        .onAppear {
            model.refresh()
            model.recheckAccess()
        }
    }
}

/// One display's Desktops, in Mission Control order.
extension MenuView {
    var updateStatus: String {
        switch model.update {
        case .idle: ""
        case .checking: "Checking…"
        case .installing: "Updating…"
        case .upToDate: "Up to date"
        case .failed: "Couldn’t check"
        case .available(let release): "\(release.version) is out"
        }
    }
}

struct DesktopList: View {
    @ObservedObject var model: AppModel
    let desktops: [Desktop]
    @Binding var picking: String?
    let onSwitch: (Desktop) -> Void
    let onHold: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(desktops, id: \.uuid) { desktop in
                DesktopRow(
                    model: model,
                    desktop: desktop,
                    picking: Binding(
                        get: { picking == desktop.uuid },
                        set: { picking = $0 ? desktop.uuid : nil }),
                    onSwitch: { onSwitch(desktop) },
                    onHold: onHold)
            }
        }
    }
}

struct DesktopRow: View {
    @ObservedObject var model: AppModel
    let desktop: Desktop
    @Binding var picking: Bool
    let onSwitch: () -> Void
    let onHold: () -> Void

    @State private var editing = false
    @State private var customOpen = false
    @State private var hue = 0.0
    @State private var hovering = false
    @State private var pressed = false
    @State private var suppressTap = false
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Tint? { model.labels.color(for: desktop.uuid) }
    private var name: String { model.labels.name(for: desktop) }
    private var isCurrent: Bool { model.snapshot.current[desktop.display] == desktop.uuid }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    picking.toggle()
                    if !picking { customOpen = false }
                } label: { dot }
                    .buttonStyle(.plain)
                    .help("Choose a color")
                    .accessibilityLabel("Color for \(name)")

                if editing {
                    TextField(desktop.defaultName, text: $draft)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit(commit)
                        .onExitCommand { editing = false }
                        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                    Button("Save", action: commit)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Save the name (or press Return)")
                } else {
                    Text(name)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if isCurrent && !editing {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Current Desktop")
                }
            }
            .frame(height: Metrics.rowHeight - 4)
            .padding(.horizontal, Metrics.inset)
            .background(RoundedRectangle(cornerRadius: 6).fill(highlight))
            .contentShape(Rectangle())
            .gesture(editing ? nil : taps)
            .simultaneousGesture(editing ? nil : pressTracking)
            .simultaneousGesture(editing ? nil : hold)
            .onHover { hovering = $0 }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Switches to this Desktop")
            .accessibilityAction(named: "Rename", beginEditing)
            .accessibilityAction(named: "Move in Mission Control", onHold)

            if picking { swatches }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: picking)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: customOpen)
    }

    private var highlight: Color {
        if pressed { return .primary.opacity(0.12) }
        return .primary.opacity(hovering || editing ? 0.07 : 0)
    }

    // MARK: Gestures

    /// Double-click renames; a single click switches once the double-click window has passed.
    private var taps: some Gesture {
        TapGesture(count: 2).onEnded(beginEditing)
            .exclusively(before: TapGesture().onEnded {
                if suppressTap { return }
                onSwitch()
            })
    }

    /// Highlights the row the moment it's pressed, before the click is decided.
    private var pressTracking: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in pressed = true }
            .onEnded { _ in pressed = false }
    }

    /// Holding a row opens Mission Control, where Desktops really move. Petal's list follows.
    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.4)
            .onEnded { _ in
                suppressTap = true
                pressed = false
                onHold()
                // The release can still look like a click; ignore it until the double-click window ends.
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval + 0.1) { suppressTap = false }
            }
    }

    // MARK: Colors

    private var swatches: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Button { model.clearColor(desktop) } label: {
                    Circle()
                        .strokeBorder(.secondary, lineWidth: 1.5)
                        .overlay(Rectangle().fill(.secondary).frame(width: 1.5).rotationEffect(.degrees(45)))
                        .clipShape(Circle())
                        .frame(width: 16, height: 16)
                        .overlay(selectionRing(tint == nil))
                }
                .buttonStyle(.plain)
                .help("No color")
                .accessibilityLabel("No color")
                .accessibilityAddTraits(tint == nil ? .isSelected : [])

                ForEach(Swatch.allCases) { option in
                    Button { model.toggleColor(desktop, option) } label: {
                        Circle()
                            .fill(option.color)
                            .frame(width: 16, height: 16)
                            .overlay(selectionRing(tint == .swatch(option)))
                    }
                    .buttonStyle(.plain)
                    .help(option.rawValue.capitalized)
                    .accessibilityLabel(option.rawValue.capitalized)
                    .accessibilityAddTraits(tint == .swatch(option) ? .isSelected : [])
                }

                Button {
                    hue = tint?.hue ?? hue
                    customOpen.toggle()
                } label: {
                    Circle()
                        .fill(AngularGradient(colors: Self.rainbow, center: .center))
                        .frame(width: 16, height: 16)
                        .overlay(selectionRing(isCustom))
                }
                .buttonStyle(.plain)
                .help("Custom color")
                .accessibilityLabel("Custom color")
                .accessibilityAddTraits(isCustom ? .isSelected : [])
            }

            if customOpen {
                HueStrip(hue: hue) { newHue in
                    hue = newHue
                    model.setCustomColor(desktop, hue: newHue)
                }
                .padding(.trailing, 4)
                .transition(.opacity)
            }
        }
        .padding(.leading, Metrics.inset + 28)
        .padding(.bottom, 6)
        .transition(.opacity)
    }

    private func selectionRing(_ selected: Bool) -> some View {
        Circle().strokeBorder(.primary.opacity(selected ? 0.9 : 0), lineWidth: 2).padding(-3)
    }

    static let rainbow = stride(from: 0.0, through: 1.0, by: 1.0 / 6).map {
        Color(hue: $0, saturation: Tint.stripSaturation, brightness: Tint.stripBrightness)
    }

    private var isCustom: Bool {
        if case .custom = tint { return true }
        return false
    }

    private var dot: some View {
        Group {
            if let tint {
                Circle().fill(tint.color)
            } else {
                Circle().strokeBorder(.secondary, lineWidth: 1.5)
            }
        }
        .frame(width: 12, height: 12)
        .overlay(Circle().strokeBorder(.primary.opacity(picking ? 0.6 : 0), lineWidth: 1.5).padding(-3))
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
    }

    // MARK: Rename

    private func beginEditing() {
        draft = model.labels.all[desktop.uuid]?.name ?? ""
        editing = true
        focused = true
        // Select the old name so typing replaces it.
        DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
    }

    private func commit() {
        guard editing else { return }
        model.rename(desktop, to: draft)
        editing = false
    }
}

/// MenuBarExtra grows its window when the menu gets taller but never shrinks it,
/// which leaves a see-through band above the rows. This sizes the window to the
/// menu every time the menu's height changes, keeping the top edge under the menu bar.
struct FitWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class Probe: NSView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            DispatchQueue.main.async { [weak self] in self?.fit() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            fit()
        }

        private func fit() {
            guard let window, let content = window.contentView else { return }
            let height = frame.height
            guard height > 0, abs(content.frame.height - height) > 0.5 else { return }
            var rect = window.frame
            rect.origin.y += rect.height - height
            rect.size.height = height
            window.setFrame(rect, display: true)
        }
    }
}

/// Picks the name's typeface. Each choice is drawn in its own font, and new ones come
/// from Google Fonts (typed by name, right here) or from a font file.
struct FontRow: View {
    @ObservedObject var model: AppModel
    let onImport: () -> Void
    @State private var addingGoogle = false

    private var title: String {
        if case .custom(let name) = model.nameFont {
            return model.addedFonts.first { $0.postScriptName == name }?.family ?? name
        }
        return model.nameFont.title
    }

    var body: some View {
        VStack(spacing: 0) {
            LabeledRow(title: "Font") {
                Spacer()
                Menu {
                    Picker("Font", selection: $model.nameFont) {
                        ForEach(NameFont.builtIn, id: \.self) { font in
                            Text(font.title).font(font.font(size: 13)).tag(font)
                        }
                        if !model.addedFonts.isEmpty {
                            Divider()
                            ForEach(model.addedFonts) { added in
                                Text(added.family).font(.custom(added.postScriptName, size: 13))
                                    .tag(NameFont.custom(postScriptName: added.postScriptName))
                            }
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Divider()
                    Button("Add from Google Fonts…") {
                        withAnimation(Metrics.spring) { addingGoogle = true }
                    }
                    Button("Import Font File…", action: onImport)
                } label: {
                    Text(title).font(model.nameFont.font(size: 13))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Font, \(title)")
            }

            if addingGoogle {
                GoogleFontBrowser(model: model, catalog: model.googleFonts) {
                    withAnimation(Metrics.spring) { addingGoogle = false }
                    model.clearFontStatus()
                }
                .transition(.opacity)
            }

            if let status = model.fontStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.bottom, 4)
                    .transition(.opacity)
            }
        }
        .onChange(of: model.nameFont) { _, _ in
            if model.fontStatus == nil { withAnimation(Metrics.spring) { addingGoogle = false } }
        }
        .animation(Metrics.spring, value: model.fontStatus)
    }
}

/// A small picture of the screen. The name sits where it will on the wallpaper; click
/// any of the nine spots to move it there.
struct PositionPicker: View {
    @Binding var position: NamePosition
    let name: String
    let font: NameFont
    let color: Color?
    @State private var hovering: NamePosition?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.33, blue: 0.52), Color(red: 0.12, green: 0.16, blue: 0.3)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            // The menu bar, so top reads as top.
            VStack { Rectangle().fill(.white.opacity(0.18)).frame(height: 5); Spacer() }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            Text(name)
                .font(font.font(size: 12))
                .foregroundStyle((color ?? .white).opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 8)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: position.alignment)
                .animation(Metrics.spring, value: position)

            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            let spot = NamePosition.allCases[row * 3 + column]
                            Button { position = spot } label: {
                                Circle()
                                    .strokeBorder(.white.opacity(spot == hovering ? 0.9 : 0.45), lineWidth: 1)
                                    .background(Circle().fill(.white.opacity(spot == position ? 0.0 : 0.12)))
                                    .frame(width: 7, height: 7)
                                    .opacity(spot == position ? 0 : 1)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: spot.alignment)
                                    .padding(6)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering = $0 ? spot : (hovering == spot ? nil : hovering) }
                            .accessibilityLabel(spot.title)
                            .accessibilityAddTraits(spot == position ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .frame(width: 168, height: 105)
        .help("Where the name sits on the wallpaper. Click a spot to move it.")
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Metrics.inset)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A setting inside a group: a fixed-width label so the controls line up.
struct LabeledRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(.secondary).frame(width: 66, alignment: .leading)
            content
        }
        .frame(height: Metrics.rowHeight - 4)
        .padding(.horizontal, Metrics.inset)
    }
}

struct SettingRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .frame(height: Metrics.rowHeight - 4)
        .padding(.horizontal, Metrics.inset)
    }
}

struct MenuButton: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(.secondary)
            }
            .frame(height: Metrics.rowHeight - 4)
            .padding(.horizontal, Metrics.inset)
            .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct Notice: View {
    let text: String
    let action: String
    let perform: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.orange.opacity(0.14)))
        .padding(.top, 6)
    }
}

/// A strip of hues you drag along to pick any color. It responds on press,
/// not release, and keeps following the pointer while it moves.
struct HueStrip: View {
    let hue: Double
    let onChange: (Double) -> Void

    private let knob: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let track = max(geo.size.width - knob, 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: DesktopRow.rainbow, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 10)
                Circle()
                    .fill(Color(hue: hue, saturation: Tint.stripSaturation, brightness: Tint.stripBrightness))
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: knob)
                    .offset(x: hue * track)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onChange(min(max((drag.location.x - knob / 2) / track, 0), 1))
            })
        }
        .frame(height: knob)
        .accessibilityElement()
        .accessibilityLabel("Custom color")
        .accessibilityValue("Hue \(Int(hue * 360)) degrees")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1.0 / 24 : -1.0 / 24
            onChange(min(max(hue + step, 0), 1))
        }
    }
}
