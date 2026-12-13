import Foundation

/// Where the Desktop's name sits on the screen: one of nine spots.
public enum NamePosition: String, CaseIterable, Identifiable, Sendable {
    case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight

    public var id: String { rawValue }

    /// 0, 1 or 2 across and down, for laying the spots out as a 3 × 3 grid.
    public var column: Int { Self.allCases.firstIndex(of: self)! % 3 }
    public var row: Int { Self.allCases.firstIndex(of: self)! / 3 }

    public var title: String {
        switch self {
        case .topLeft: "Top left"
        case .top: "Top"
        case .topRight: "Top right"
        case .left: "Left"
        case .center: "Center"
        case .right: "Right"
        case .bottomLeft: "Bottom left"
        case .bottom: "Bottom"
        case .bottomRight: "Bottom right"
        }
    }

    /// A stored value, or Center when it's missing or unknown.
    public static func load(_ raw: String?) -> NamePosition {
        raw.flatMap(NamePosition.init(rawValue:)) ?? .center
    }
}

/// The typeface of the Desktop's name: a system design, or a font Petal registered
/// (imported or from Google Fonts), stored by its PostScript name.
public enum NameFont: Equatable, Hashable, Sendable {
    case rounded, system, serif, mono
    case custom(postScriptName: String)

    public static let builtIn: [NameFont] = [.rounded, .system, .serif, .mono]
    private static let customPrefix = "font:"

    public var raw: String {
        switch self {
        case .rounded: "rounded"
        case .system: "system"
        case .serif: "serif"
        case .mono: "mono"
        case .custom(let name): Self.customPrefix + name
        }
    }

    public var title: String {
        switch self {
        case .rounded: "Rounded"
        case .system: "System"
        case .serif: "Serif"
        case .mono: "Monospaced"
        case .custom(let name): name
        }
    }

    /// A stored value, or Rounded when it's missing, unknown, or names a font
    /// that isn't available any more (`available` holds the registered PostScript names).
    public static func load(_ raw: String?, available: Set<String>) -> NameFont {
        guard let raw else { return .rounded }
        if let builtIn = builtIn.first(where: { $0.raw == raw }) { return builtIn }
        guard raw.hasPrefix(customPrefix) else { return .rounded }
        let name = String(raw.dropFirst(customPrefix.count))
        return available.contains(name) ? .custom(postScriptName: name) : .rounded
    }
}

/// Fetching one font from Google Fonts: the only network request Petal makes, and only
/// when someone adds a Google font. No key is needed: the CSS API gives a plain client
/// one TrueType file per family.
public enum GoogleFonts {
    public static let maxBytes = 10 * 1024 * 1024

    /// The CSS URL for a family's bold, or its regular when `bold` is false; nil for a
    /// name that can't be a Google family (letters, digits and spaces, up to 64).
    public static func cssURL(family input: String, bold: Bool) -> URL? {
        let family = input.trimmingCharacters(in: .whitespaces)
        guard !family.isEmpty, family.count <= 64,
              family.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }),
              family.unicodeScalars.allSatisfy(\.isASCII)
        else { return nil }
        var parts = URLComponents(string: "https://fonts.googleapis.com/css2")!
        parts.queryItems = [URLQueryItem(name: "family", value: bold ? "\(family):wght@700" : family)]
        return parts.url
    }

    /// The first font file the CSS points at, accepted only from Google's font host over https.
    public static func fontURL(css: String) -> URL? {
        guard let start = css.range(of: "url("),
              let end = css[start.upperBound...].firstIndex(of: ")"),
              let url = URL(string: String(css[start.upperBound..<end]).trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))),
              url.scheme == "https", url.host == "fonts.gstatic.com"
        else { return nil }
        return url
    }
}
