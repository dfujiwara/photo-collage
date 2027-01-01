import Darwin
import Foundation

/// What a renderer's run prints and exits with: its JSON result, and the failure, if any.
public protocol ToolResult {
    func json() throws -> String
    var failure: PhotosFailure? { get }
}

extension ComposeResult: ToolResult {}
extension ReelResult: ToolResult {}
extension ReelDraftResult: ToolResult {}

// The two `run` overloads are told apart by `await`, so a trailing closure is not ambiguous.
// swift-format-ignore: AmbiguousTrailingClosureOverload
/// How `compose-collage` and `compose-reel` start and end: parse the command line, print help or
/// the version, or run the request, print its JSON on stdout, and exit with its status. Messages
/// go to stderr, prefixed with the tool's name.
public struct ToolRunner {
    let tool: String

    public init(_ tool: String) { self.tool = tool }

    /// The parsed command line; on a usage error exits 2, on any other 1.
    public func parse<Invocation>(_ parse: ([String]) throws -> Invocation) -> Invocation {
        do {
            return try parse(Array(CommandLine.arguments.dropFirst()))
        } catch let usage as UsageError {
            fail(usage.message, code: 2)
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Prints `text`, such as the usage or version, and exits 0.
    public func print(_ text: String) -> Never {
        Swift.print(text)
        exit(0)
    }

    /// Runs `work` with the files it writes private to this macOS user, then reports its result.
    public func run<Result: ToolResult>(_ work: () throws -> Result) -> Never {
        umask(0o077)
        do {
            report(try work())
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Runs `work` with the files it writes private to this macOS user, then reports its result.
    public func run<Result: ToolResult>(_ work: () async throws -> Result) async -> Never {
        umask(0o077)
        do {
            report(try await work())
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func report(_ result: some ToolResult) -> Never {
        do {
            FileHandle.standardOutput.write(Data((try result.json() + "\n").utf8))
        } catch {
            fail(error.localizedDescription)
        }
        if let failure = result.failure { fail(failure.message, code: failure.exitCode) }
        exit(0)
    }

    private func fail(_ message: String, code: Int32 = 1) -> Never {
        FileHandle.standardError.write(Data("\(tool): \(message)\n".utf8))
        exit(code)
    }
}
