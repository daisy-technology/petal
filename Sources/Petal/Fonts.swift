import AppKit
import CoreText
import PetalCore
import SwiftUI

/// Fonts the person added, kept in `~/Library/Application Support/Petal/Fonts` and
/// registered for Petal only (they don't show up in other apps).
@MainActor
enum FontLibrary {
    struct Added: Identifiable, Hashable {
        let postScriptName: String
        let family: String
        var id: String { postScriptName }
    }

    enum Failure: LocalizedError {
        case notAFont, tooBig, notFound, download(String)

        var errorDescription: String? {
            switch self {
            case .notAFont: "That file isn't a font Petal can use."
            case .tooBig: "That font is over 10 MB."
            case .notFound: "Google Fonts has no family with that name."
            case .download(let reason): "Couldn't download it: \(reason)"
            }
        }
    }

    static var folder: URL {
        Labels.defaultFile.deletingLastPathComponent().appendingPathComponent("Fonts", isDirectory: true)
    }

    /// Registers every saved font. Call once at launch.
    static func loadAll() -> [Added] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap(register).sorted { $0.family.localizedStandardCompare($1.family) == .orderedAscending }
    }

    /// Copies a font file the person picked into Petal's folder and registers it.
    static func importFile(_ url: URL) throws -> Added {
        let data = try Data(contentsOf: url)
        return try save(data, suggestedName: url.lastPathComponent)
    }

    /// Downloads a family's bold (or regular, when it has no bold) from Google Fonts.
    static func addGoogle(family: String) async throws -> Added {
        for bold in [true, false] {
            guard let cssURL = GoogleFonts.cssURL(family: family, bold: bold) else { throw Failure.notFound }
            let (css, response) = try await fetch(cssURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            guard let fontURL = GoogleFonts.fontURL(css: String(decoding: css, as: UTF8.self)) else { throw Failure.notFound }
            let (font, fontResponse) = try await fetch(fontURL)
            guard (fontResponse as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.download("the font file didn't come") }
            return try save(font, suggestedName: fontURL.lastPathComponent)
        }
        throw Failure.notFound
    }

    private static func fetch(_ url: URL) async throws -> (Data, URLResponse) {
        do {
            // Ephemeral: no cookies or cache kept from Google.
            return try await URLSession(configuration: .ephemeral).data(from: url)
        } catch {
            throw Failure.download(error.localizedDescription)
        }
    }

    private static func save(_ data: Data, suggestedName: String) throws -> Added {
        guard data.count <= GoogleFonts.maxBytes else { throw Failure.tooBig }
        guard let descriptor = (CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor])?.first,
              let postScriptName = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String
        else { throw Failure.notAFont }
        let ext = (suggestedName as NSString).pathExtension.lowercased()
        let file = folder.appendingPathComponent(postScriptName).appendingPathExtension(["ttf", "otf", "ttc"].contains(ext) ? ext : "ttf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        guard let added = register(file) else { throw Failure.notAFont }
        return added
    }

    private static func register(_ file: URL) -> Added? {
        guard let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first,
              let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String
        else { return nil }
        // Already registered (a second import of the same font) is fine.
        CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String ?? name
        return Added(postScriptName: name, family: family)
    }
}

extension NameFont {
    /// The SwiftUI font for the name at `size`, bold where the design has a bold.
    func font(size: Double) -> Font {
        switch self {
        case .rounded: .system(size: size, weight: .bold, design: .rounded)
        case .system: .system(size: size, weight: .bold)
        case .serif: .system(size: size, weight: .bold, design: .serif)
        case .mono: .system(size: size, weight: .bold, design: .monospaced)
        case .custom(let name): .custom(name, size: size)
        }
    }
}
