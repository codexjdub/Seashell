import Foundation

/// What the pill at the bottom of a shelf says after items were moved to the
/// Trash, put back or moved to another shelf, beside its Undo button.
public enum UndoPillText {
    public enum Action: Equatable, Sendable {
        case movedToTrash
        case putBack
        case moved(toShelf: String)
        /// A stack's items spread out onto its shelf; `names` are the stacks.
        case unstacked
    }

    /// `names`: the items it worked for. One is named, more are counted; nil
    /// if there were none.
    public static func text(for action: Action, names: [String]) -> String? {
        guard let first = names.first else { return nil }
        let what = names.count == 1 ? "“\(first)”" : "\(names.count) items"
        switch action {
        case .movedToTrash: return "Moved \(what) to the Trash"
        case .putBack: return "Put \(what) back"
        case .moved(let shelf): return "Moved \(what) to “\(shelf)”"
        case .unstacked: return names.count == 1 ? "Unstacked “\(first)”" : "Unstacked \(names.count) stacks"
        }
    }
}
