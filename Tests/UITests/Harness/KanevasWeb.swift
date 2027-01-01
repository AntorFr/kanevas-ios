import Foundation
import XCTest

/// The pinned web archive of Kanevas (AD-web-epingle-1 to 3): `Scripts/fetch-kanevas-web.sh` downloads, checks and
/// unpacks it outside the repository tree; the stub is its `lancer-bouchon.mjs`. Nothing of Kanevas is committed here.
enum KanevasWeb {
    private final class BundleMarker {}

    /// A repository file copied into the test bundle (`project.yml`, KanevasUITests). Never read through `#filePath`:
    /// Xcode Cloud runs the tests on a machine that does not have the sources.
    private static func bundled(_ name: String) throws -> URL {
        guard let root = Bundle(for: BundleMarker.self).resourceURL else { throw HarnessError("the test bundle has no resources") }
        let file = root.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { throw HarnessError("\(name) is missing from the test bundle") }
        return file
    }

    /// The version pinned in `KANEVAS_WEB_VERSION` (copied into the bundle at build time).
    static func pinnedVersion() throws -> String {
        let file = try bundled("KANEVAS_WEB_VERSION")
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let line = text.split(separator: "\n").first.map({ $0.trimmingCharacters(in: .whitespaces) }), !line.isEmpty
        else { throw HarnessError("KANEVAS_WEB_VERSION is missing or empty") }
        return line
    }

    private static var cached: (path: String, version: String)?

    /// The unpacked archive folder; fetched once per run. A script failure (exit 1 or 3) is repeated verbatim.
    static func path() throws -> String {
        if let cached { return cached.path }
        let script = try bundled("fetch-kanevas-web.sh").path
        let pinned = try pinnedVersion()
        let env = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": NSHomeDirectory(),
                   "TMPDIR": NSTemporaryDirectory()]
        let result = try Spawn.capture("/bin/sh", [script, pinned], env: env)
        let last = result.out.split(separator: "\n").last.map(String.init) ?? ""
        guard result.code == 0, !last.isEmpty else {
            throw HarnessError("fetch-kanevas-web.sh failed (exit \(result.code)): \(result.out.suffix(1500))")
        }
        let version = try archiveVersion(at: last)
        guard version == pinned.drop(while: { $0 == "v" }) else {
            throw HarnessError("archive VERSION \(version) differs from KANEVAS_WEB_VERSION \(pinned)")
        }
        cached = (last, version)
        // Trace at the head of the suite.
        NSLog("Kanevas web archive: VERSION \(version) (KANEVAS_WEB_VERSION \(pinned)) at \(last)")
        return last
    }

    /// The `VERSION` file of the unpacked archive, without a leading `v`.
    static func archiveVersion(at folder: String) throws -> String {
        guard let text = try? String(contentsOfFile: folder + "/VERSION", encoding: .utf8) else {
            throw HarnessError("no VERSION file in the archive at \(folder)")
        }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(line.drop(while: { $0 == "v" }))
    }
}
