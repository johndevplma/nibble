import Foundation

/// The curated per-workspace accent palette. Raw values are persisted in UserDefaults
/// (with the workspace list) and name the asset-catalog colors (`Accent<Name>`).
public enum WorkspaceAccent: String, Codable, CaseIterable, Sendable {
    case midnight, ember, blue, forest, plum, graphite, rose, teal, ochre

    /// The brand color: the first workspace's accent, and the app's before there is one.
    public static let standard = midnight

    public var displayName: String {
        switch self {
        case .midnight: "Midnight"
        case .ember: "Ember"
        case .blue: "Ink Blue"
        case .forest: "Forest"
        case .plum: "Plum"
        case .graphite: "Graphite"
        case .rose: "Rose"
        case .teal: "Teal"
        case .ochre: "Ochre"
        }
    }

    /// Asset catalog color name.
    public var assetName: String { "Accent" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The next color for a new workspace: the first palette color nobody uses; once all are
    /// taken, the least-used one (palette order breaks ties), so assignment wraps around.
    public static func next(after used: [WorkspaceAccent]) -> WorkspaceAccent {
        let counts = Dictionary(used.map { ($0, 1) }, uniquingKeysWith: +)
        return allCases.min { (counts[$0] ?? 0) < (counts[$1] ?? 0) } ?? .standard
    }
}
