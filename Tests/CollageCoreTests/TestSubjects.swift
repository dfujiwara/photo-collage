import CollageCore
import CoreGraphics

/// Finds nothing, so crops stay centred. Render tests use it instead of Vision: Vision's calls block
/// their thread, and a parallel run of many of them starves Swift's thread pool until it deadlocks.
let noSubjects: SubjectDetector = { _ in .none }
