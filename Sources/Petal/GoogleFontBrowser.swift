import PetalCore
import SwiftUI

/// Petal's icon and name at the top of the menu, and a button when a newer Petal is out.
struct BrandHeader: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            Text("Petal").font(.headline)
            Spacer()
            if case .available(let release) = model.update {
                Button("Update to \(release.version)", action: model.installUpdate)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Downloads Petal \(release.version) from GitHub, replaces this copy and reopens Petal.")
                    .transition(.opacity)
            } else if model.update == .installing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Updating…").font(.caption).foregroundStyle(.secondary)
                }
                .transition(.opacity)
            } else if let version = AppModel.version {
                Text(version).font(.caption).foregroundStyle(.tertiary)
            }
        }
        .animation(Metrics.spring, value: model.update)
        .padding(.horizontal, Metrics.inset)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }
}

/// Every Google Fonts family, searchable, each name drawn in its own font.
/// Clicking one downloads it and makes it the name's font.
struct GoogleFontBrowser: View {
    @ObservedObject var model: AppModel
    @ObservedObject var catalog: GoogleCatalog
    let onClose: () -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(prompt, text: $query)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit { if let first = results.first { pick(first) } }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Button("Done", action: onClose).controlSize(.small)
            }
            content.frame(height: 168)
        }
        .padding(.horizontal, Metrics.inset)
        .padding(.bottom, 6)
        .task { await catalog.load() }
        .onAppear { focused = true }
    }

    private var families: [GoogleFonts.Family] {
        if case .ready(let families) = catalog.state { return families }
        return []
    }

    private var results: [GoogleFonts.Family] { GoogleFonts.search(query, in: families) }

    private var prompt: String {
        families.isEmpty ? "Search Google Fonts" : "Search \(families.count.formatted()) families"
    }

    @ViewBuilder private var content: some View {
        switch catalog.state {
        case .idle, .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Loading Google Fonts…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let reason):
            VStack(spacing: 6) {
                Text("Couldn’t load Google Fonts.")
                Text(reason).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Try Again") { Task { await catalog.retry() } }.controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            if results.isEmpty {
                Text("No family matches “\(query)”.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { family in
                            GoogleFontRow(family: family,
                                          preview: catalog.previews[family.family],
                                          added: model.addedFonts.contains { $0.family == family.family },
                                          downloading: model.downloadingFamily == family.family) { pick(family) }
                                .task(id: family.family) { await catalog.preview(family.family) }
                        }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    private func pick(_ family: GoogleFonts.Family) {
        if let added = model.addedFonts.first(where: { $0.family == family.family }) {
            model.nameFont = .custom(postScriptName: added.postScriptName)
        } else {
            model.addGoogleFont(family.family)
        }
    }
}

private struct GoogleFontRow: View {
    let family: GoogleFonts.Family
    /// Missing: still loading. nil: the preview failed, so the name shows in the system font.
    let preview: Font??
    let added: Bool
    let downloading: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(family.family)
                    .font((preview ?? nil) ?? .system(size: 15))
                    .foregroundStyle(preview == nil ? .tertiary : .primary)
                    .lineLimit(1)
                    .animation(.easeOut(duration: 0.15), value: preview == nil)
                Spacer(minLength: 4)
                if downloading {
                    ProgressView().controlSize(.mini)
                } else if added {
                    Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                } else {
                    Text(family.category).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .frame(height: 28)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(family.family)
        .accessibilityValue(added ? "Added" : family.category)
        .accessibilityHint("Uses this font for the Desktop name")
    }
}
