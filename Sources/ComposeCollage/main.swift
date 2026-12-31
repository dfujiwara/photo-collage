import CollageCore

let tool = ToolRunner("compose-collage")
switch tool.parse({ try ComposeInvocation($0) }) {
case .help: tool.print(ComposeInvocation.usage)
case .version: tool.print(ComposeInvocation.versionText)
case .compose(let request): tool.run { try request.run() }
}
