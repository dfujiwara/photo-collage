import CollageCore
import Darwin
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("compose-reel: \(message)\n".utf8))
    exit(code)
}

let invocation: ReelInvocation
do {
    invocation = try ReelInvocation(Array(CommandLine.arguments.dropFirst()))
} catch let usage as UsageError {
    fail(usage.message, code: 2)
} catch {
    fail(error.localizedDescription)
}

// The reel, its draft and their files are private to this macOS user.
umask(0o077)
do {
    let json: String
    let failure: PhotosFailure?
    switch invocation {
    case .help:
        print(ReelInvocation.usage)
        exit(0)
    case .version:
        print(ReelInvocation.versionText)
        exit(0)
    case .draft(let request):
        let result = try await request.run()
        (json, failure) = (try result.json(), result.failure)
    case .compose(let request):
        let result = try await request.run()
        (json, failure) = (try result.json(), result.failure)
    }
    FileHandle.standardOutput.write(Data((json + "\n").utf8))
    if let failure { fail(failure.message, code: failure.exitCode) }
} catch {
    fail(error.localizedDescription)
}
