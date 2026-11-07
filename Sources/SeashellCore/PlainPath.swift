import Foundation

public extension URL {
    /// The path without a folder's trailing slash, so a folder reads the same
    /// in messages and compares equal however it was spelled.
    var plainPath: String {
        var path = self.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
