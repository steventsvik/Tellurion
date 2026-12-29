import Foundation

/// A probe, never to be merged: SwiftLint must call this an error and the run must go red.
enum LintProbe {
    static let forced = NSObject() as! NSString
}
