import Foundation
import Testing

/// scripts/photos run against a stand-in app (PHOTO_COLLAGE_APP), so no test touches Photos.
private let script = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("scripts/photos")

private struct Run {
    let status: Int32
    let stdout: String
    let stderr: String
}

/// A temporary app bundle whose `photos` executable is this bash body.
private func stubApp(_ body: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("photos-stub-\(UUID().uuidString)")
    let app = folder.appendingPathComponent("Stub.app")
    let macOS = app.appendingPathComponent("Contents/MacOS")
    try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
    try """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>photos</string>
    <key>CFBundleIdentifier</key><string>test.photo-collage.stub.\(UUID().uuidString)</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    </dict></plist>
    """.write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
    let executable = macOS.appendingPathComponent("photos")
    try "#!/bin/bash\n\(body)\n".write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    return app
}

private func runScript(
    app: URL, _ arguments: [String] = ["albums"], script: URL = script,
    keepApp: Bool = false
) throws -> Run {
    let process = Process()
    process.executableURL = script
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["PHOTO_COLLAGE_APP"] = app.path
    process.environment = environment
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    let stdout = out.fileHandleForReading.readDataToEndOfFile()
    let stderr = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if !keepApp { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
    return Run(
        status: process.terminationStatus, stdout: String(decoding: stdout, as: UTF8.self),
        stderr: String(decoding: stderr, as: UTF8.self))
}

/// A stand-in that prints like the real tool and reports `status` the way it does.
private func reporting(_ status: Int32, stdout: String = "", stderr: String = "") -> String {
    """
    [[ -n '\(stdout)' ]] && printf '%s\\n' '\(stdout)'
    [[ -n '\(stderr)' ]] && printf '%s\\n' '\(stderr)' >&2
    printf '%s\\n' \(status) > "$PHOTO_COLLAGE_STATUS"
    exit \(status)
    """
}

@Suite(.serialized) struct PhotosScriptTests {
    @Test func saysHowToBuildWhenTheAppIsMissing() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(
            "missing-\(UUID().uuidString)/X.app")
        let run = try runScript(app: missing)
        #expect(run.status == 1)
        #expect(
            run.stderr
                == "photos: Photo Collage is not built. Run ./scripts/build from the project on your Mac, then retry.\n"
        )
    }

    @Test func passesOnASuccessfulResult() throws {
        let run = try runScript(app: try stubApp(reporting(0, stdout: "[]")))
        #expect(run.status == 0)
        #expect(run.stdout == "[]\n")
        #expect(run.stderr == "")
    }

    @Test(arguments: [Int32(1), 2, 3, 4])
    func keepsTheToolsExitStatusAndMessage(status: Int32) throws {
        let run = try runScript(
            app: try stubApp(
                reporting(
                    status, stdout: #"[{"id":"A","error":"x"}]"#,
                    stderr: "photos: Something to fix.")))
        #expect(run.status == status)
        #expect(run.stdout == #"[{"id":"A","error":"x"}]"# + "\n")
        #expect(run.stderr == "photos: Something to fix.\n")
    }

    @Test func reportsAToolThatStopsWithoutAResult() throws {
        let run = try runScript(app: try stubApp("kill -9 $$"))
        #expect(run.status == 1)
        #expect(
            run.stderr == "photos: Photo Collage stopped without finishing. Run the command again; "
                + "if it keeps happening, rebuild with ./scripts/build.\n")
    }
}

private let verify = script.deletingLastPathComponent().appendingPathComponent("verify-library-unchanged")

private let fingerprint = #"{"albums":1,"assets":2,"digest":"ab","lastModified":"2026-08-16T10:00:00Z"}"#

@Suite(.serialized) struct VerifyLibraryUnchangedTests {
    private func snapshot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("fingerprint-\(UUID().uuidString).json")
    }

    @Test func explainsItsUsage() throws {
        let run = try runScript(app: try stubApp("exit 1"), [], script: verify)
        #expect(run.status == 2)
        #expect(run.stderr.hasPrefix("Usage: scripts/verify-library-unchanged save FILE | check FILE"))
    }

    @Test func checkNeedsASavedFingerprint() throws {
        let run = try runScript(app: try stubApp("exit 1"), ["check", "/nonexistent/before.json"], script: verify)
        #expect(run.status == 2)
        #expect(
            run.stderr == "verify-library-unchanged: No saved fingerprint at /nonexistent/before.json. "
                + "Run scripts/verify-library-unchanged save /nonexistent/before.json before the run.\n")
    }

    @Test func anUnchangedLibraryPasses() throws {
        let file = snapshot()
        let app = try stubApp(reporting(0, stdout: fingerprint))
        #expect(try runScript(app: app, ["save", file.path], script: verify, keepApp: true).status == 0)
        let run = try runScript(app: app, ["check", file.path], script: verify)
        #expect(run.status == 0)
        #expect(run.stdout == "The Photos library is unchanged: 2 items, 1 albums.\n")
    }

    @Test func aChangedLibraryFailsAndShowsTheDifference() throws {
        let file = snapshot()
        try (fingerprint + "\n").write(to: file, atomically: true, encoding: .utf8)
        let changed = #"{"albums":1,"assets":3,"digest":"cd","lastModified":"2026-12-28T10:00:00Z"}"#
        let run = try runScript(app: try stubApp(reporting(0, stdout: changed)), ["check", file.path], script: verify)
        #expect(run.status == 1)
        #expect(run.stdout.contains("-" + fingerprint))
        #expect(run.stdout.contains("+" + changed))
        #expect(run.stderr.hasPrefix("verify-library-unchanged: The Photos library changed"))
    }

    @Test func passesOnAPhotosFailure() throws {
        let run = try runScript(
            app: try stubApp(reporting(3, stderr: "photos: Photos access is not allowed.")),
            ["save", snapshot().path], script: verify)
        #expect(run.status == 3)
        #expect(run.stderr == "photos: Photos access is not allowed.\n")
    }
}
