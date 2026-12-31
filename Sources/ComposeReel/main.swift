import CollageCore

let tool = ToolRunner("compose-reel")
switch tool.parse({ try ReelInvocation($0) }) {
case .help: tool.print(ReelInvocation.usage)
case .version: tool.print(ReelInvocation.versionText)
case .draft(let request): await tool.run { try await request.run() }
case .compose(let request): await tool.run { try await request.run() }
}
