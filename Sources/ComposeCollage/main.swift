// Placeholder so the package builds; the "compose-collage renders a JPEG" ticket fills it in.
import Foundation

let arguments = CommandLine.arguments.dropFirst()
if arguments.first == "--version" {
    print("compose-collage 0.1.0")
} else {
    FileHandle.standardError.write(Data("compose-collage is not implemented yet.\n".utf8))
    exit(1)
}
