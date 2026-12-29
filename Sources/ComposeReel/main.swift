import CollageCore
import Darwin
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("compose-reel: \(message)\n".utf8))
    exit(code)
}

let request: ReelRequest
do {
    switch try ReelInvocation(Array(CommandLine.arguments.dropFirst())) {
    case .help:
        print(ReelInvocation.usage)
        exit(0)
    case .version:
        print(ReelInvocation.versionText)
        exit(0)
    case .compose(let parsed):
        request = parsed
    }
} catch let usage as UsageError {
    fail(usage.message, code: 2)
} catch {
    fail(error.localizedDescription)
}

// The reel and its manifest are private to this macOS user.
umask(0o077)
do {
    let result = try await request.run()
    FileHandle.standardOutput.write(Data((try result.json() + "\n").utf8))
    if let failure = result.failure { fail(failure.message, code: failure.exitCode) }
} catch {
    fail(error.localizedDescription)
}
