import Foundation
import GitHubKit
import SiteKit

extension SiteChores.Edit {
    /// Commit only the exact change reviewed by the user. A concurrent update needs another review.
    public static func reviewed(before: [String: String], after: [String: String], title: String) -> Self {
        Self(headline: title, title: title, paths: Array(before.keys).sorted()) { current in
            guard before.allSatisfy({ current[$0.key] == $0.value }) else { throw ReviewedEditProblem.changed }
            return after
        }
    }
}

public enum TagMaintenance {
    public static func rename(_ source: String, to destination: String, files: [String: String]) throws -> [String: String] {
        let target = Tags.normalize(destination)
        guard !source.isEmpty, !target.isEmpty else { throw ReviewedEditProblem.invalidTag }
        var changed: [String: String] = [:]
        for (path, text) in files {
            var post = try Post(parsing: text)
            guard post.tags.contains(source) else { continue }
            var seen: Set<String> = []
            post.tags = post.tags.map { $0 == source ? target : $0 }.filter { seen.insert($0).inserted }
            if post.serialized() != text { changed[path] = post.serialized() }
        }
        return changed
    }
}

public enum ReviewedEditProblem: Error, LocalizedError {
    case changed, invalidTag
    public var errorDescription: String? {
        switch self {
        case .changed: "A file changed since your review. Reload and review the changes again."
        case .invalidTag: "Choose a source tag and enter a nonempty destination tag."
        }
    }
}
