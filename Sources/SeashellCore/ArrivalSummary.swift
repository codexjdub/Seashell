import Foundation

/// What's new on the shelves, in a line for the shell's tooltip: "2 new on
/// Work, 1 on Trip", in the tabs' order.
public enum ArrivalSummary {
    /// `arrivals`: new items' names by shelf; `order`: the shelves' names as
    /// the tabs show them. Nil when nothing is new.
    public static func text(_ arrivals: [String: Set<String>], order: [String]) -> String? {
        let listed = order + arrivals.keys.filter { !order.contains($0) }.sorted()
        let counts = listed.compactMap { name in arrivals[name].flatMap { $0.isEmpty ? nil : (name, $0.count) } }
        guard let first = counts.first else { return nil }
        return (["\(first.1) new on \(first.0)"] + counts.dropFirst().map { "\($0.1) on \($0.0)" }).joined(separator: ", ")
    }
}
