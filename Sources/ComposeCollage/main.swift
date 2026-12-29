import CollageCore
import Darwin
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("compose-collage: \(message)\n".utf8))
    exit(code)
}

let request: ComposeRequest
do {
    switch try ComposeInvocation(Array(CommandLine.arguments.dropFirst())) {
    case .help:
        print(ComposeInvocation.usage)
        exit(0)
    case .version:
        print(ComposeInvocation.versionText)
        exit(0)
    case .compose(let parsed):
        request = parsed
    }
} catch let usage as UsageError {
    fail(usage.message, code: 2)
} catch {
    fail(error.localizedDescription)
}

// The collage and its manifest are private to this macOS user.
umask(0o077)
do {
    let result = try request.run()
    FileHandle.standardOutput.write(Data((try result.json() + "\n").utf8))
    if let failure = result.failure { fail(failure.message, code: failure.exitCode) }
} catch {
    fail(error.localizedDescription)
}
