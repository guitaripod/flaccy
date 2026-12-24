import Foundation

/// Where a list's selection belongs after its rows changed.
public enum KeptRows {

    /// The rows that hold what was selected before, wherever they stand now. When nothing but the selected rows was taken
    /// out, it is the row that moved up into the first one's place, so the keyboard goes on from there.
    public static func selection<Name: Hashable>(_ selected: IndexSet, from before: [Name], to after: [Name]) -> IndexSet {
        let names = Set(selected.filter(before.indices.contains).map { before[$0] })
        guard !names.isEmpty else { return [] }
        let kept = IndexSet(after.indices.filter { names.contains(after[$0]) })
        guard kept.isEmpty, let first = selected.first, !after.isEmpty else { return kept }
        return after == before.filter { !names.contains($0) } ? IndexSet(integer: min(first, after.count - 1)) : []
    }
}
