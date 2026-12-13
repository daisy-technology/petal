import CryptoKit
import Foundation

/// Puts a downloaded Petal.zip in place of the running app.
/// Trust is the same as a manual download: the zip comes from the GitHub release over https,
/// and must match the SHA-256 published with it. Petal is ad-hoc signed, so there's no team to check.
enum Installer {
    enum Failure: Error { case checksum, notPetal, command(String) }

    static func install(zip: URL, sha256: String, bundleID: String, over app: URL) throws {
        let digest = SHA256.hash(data: try Data(contentsOf: zip, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == sha256.lowercased() else { throw Failure.checksum }

        // On the app's own volume, so the swap below is a rename.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                 appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run("/usr/bin/ditto", "-x", "-k", zip.path, folder.path)
        let new = folder.appendingPathComponent("Petal.app")
        guard Bundle(url: new)?.bundleIdentifier == bundleID else { throw Failure.notPetal }
        try run("/usr/bin/codesign", "--verify", "--deep", "--strict", new.path)
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.command(tool) }
    }
}
