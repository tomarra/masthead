import SiteKit

/// The kinds of change the app turns into a branch and pull request, with the naming rules from the spec.
/// PR titles follow the site's semantic-PR check (`feat:`, `fix:`, `chore:`).
public enum ChangeKind: Hashable, Sendable {
    /// A new post or note: `post/<date>-<slug>`, `feat: <title>`.
    case newPost(PostPath, title: String)
    /// An edit to a published post: `edit/<slug>`, `fix: update <title>`.
    case editPost(slug: String, title: String)
    /// Tags, pages, config, assets, dictionary: `chore/<topic>-<date>`, `chore: <summary>`.
    case chore(topic: String, summary: String, date: PostDate)
    /// Link-checker fixes: `fix/links-<date>`, `fix: repair broken links`.
    case linkFixes(date: PostDate)

    public var branchName: String {
        switch self {
        case .newPost(let path, _): path.newPostBranch
        case .editPost(let slug, _): "edit/\(slug)"
        case .chore(let topic, _, let date): "chore/\(topic)-\(date)"
        case .linkFixes(let date): "fix/links-\(date)"
        }
    }

    public var pullRequestTitle: String {
        switch self {
        case .newPost(_, let title): "feat: \(title)"
        case .editPost(_, let title): "fix: update \(title)"
        case .chore(_, let summary, _): "chore: \(summary)"
        case .linkFixes: "fix: repair broken links"
        }
    }
}
