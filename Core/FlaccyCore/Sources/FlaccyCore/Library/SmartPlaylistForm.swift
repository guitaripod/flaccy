import Foundation

/// The smart playlist editor's state on every Apple client: the name, all-or-any, one row per rule with the text in its
/// fields, the limit, what stops a save and the rules a save stores. Mirrors `SmartPlaylistForm` in
/// `linux/shared/src/smart_playlist.rs`.
public struct SmartPlaylistForm: Sendable, Equatable {

    public struct Row: Sendable, Equatable, Identifiable {
        public let id: Int
        public var field: SmartField
        public var op: SmartOperator
        public var text: String
        public var number: String
        public var upper: String
        public var unit: SmartDateUnit

        /// Whether the row shows a text field, one number, two numbers (`between`), a count and a unit, or nothing more.
        public var shows: Shows {
            switch field.kind {
            case .text: .text
            case .number: op == .between ? .range : .number
            case .date: .period
            case .flag: .nothing
            }
        }

        public enum Shows: Sendable { case text, number, range, period, nothing }
    }

    public enum Problem: Sendable, Equatable {
        case missingName
        case missingText(row: Int)
        case badNumber(row: Int)
        case badLimit
    }

    public var name: String
    public var match: SmartPlaylistRules.Match
    public private(set) var rows: [Row]
    public var limited: Bool
    public var limitCount: String
    public var limitUnit: SmartLimitUnit
    public var limitBy: SmartSelection
    private var nextID: Int
    private let original: SmartPlaylistRules?

    /// A new smart playlist starts with one rule (Artist contains) and no limit; an existing one shows its rules.
    public init(name: String = "", rules: SmartPlaylistRules? = nil) {
        self.name = name
        original = rules
        match = rules?.match ?? .all
        let conditions = rules?.conditions ?? [SmartCondition(field: .artist, op: .contains)]
        rows = conditions.enumerated().map { Self.row(id: $0.offset, $0.element) }
        nextID = rows.count
        limited = rules?.limit != nil
        limitCount = String(rules?.limit?.count ?? 25)
        limitUnit = rules?.limit?.unit ?? .songs
        limitBy = rules?.limit?.by ?? .random
    }

    /// Adds a rule on the same field as the one before it (or Artist), with that field's first operator, and returns its id.
    @discardableResult
    public mutating func addRow() -> Int {
        let field = rows.last?.field ?? .artist
        let id = nextID
        nextID += 1
        rows.append(Row(id: id, field: field, op: field.operators[0], text: "", number: "", upper: "", unit: .days))
        return id
    }

    /// Removes a rule; the last one cannot go, since a smart playlist with no rules is the whole library.
    public mutating func removeRow(id: Int) {
        guard rows.count > 1 else { return }
        rows.removeAll { $0.id == id }
    }

    public var canRemoveRows: Bool { rows.count > 1 }

    /// Changes a rule's field. A field of another kind starts over with its own first operator and empty values.
    public mutating func setField(_ field: SmartField, row id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        let before = rows[index].field
        rows[index].field = field
        if before.kind != field.kind {
            rows[index].op = field.operators[0]
            rows[index].text = ""
            rows[index].number = ""
            rows[index].upper = ""
            rows[index].unit = .days
        } else if !field.operators.contains(rows[index].op) {
            rows[index].op = field.operators[0]
        }
    }

    public mutating func setOperator(_ op: SmartOperator, row id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].field.operators.contains(op) else { return }
        rows[index].op = op
    }

    public mutating func setText(_ text: String, row id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].text = text
    }

    public mutating func setNumber(_ text: String, row id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].number = text
    }

    public mutating func setUpper(_ text: String, row id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].upper = text
    }

    public mutating func setUnit(_ unit: SmartDateUnit, row id: Int) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].unit = unit
    }

    /// The first reason the editor cannot save, top to bottom. `row` is the rule's position.
    public var problem: Problem? {
        if TrackInfoRules.cleanedText(name).isEmpty { return .missingName }
        for (position, row) in rows.enumerated() {
            switch row.shows {
            case .text:
                if row.op != .is, row.op != .isNot, TrackInfoRules.cleanedText(row.text).isEmpty { return .missingText(row: position) }
            case .number, .period:
                if Self.count(row.number) == nil { return .badNumber(row: position) }
            case .range:
                if Self.count(row.number) == nil || Self.count(row.upper) == nil { return .badNumber(row: position) }
            case .nothing:
                break
            }
        }
        if limited, (Self.count(limitCount) ?? 0) < 1 { return .badLimit }
        return nil
    }

    /// The rules a save stores, or nil while there is a problem. A random limit keeps its old seed unless the limit
    /// changed, so saving a rename does not pick a new handful of songs.
    public func rules(newSeed: UInt64) -> SmartPlaylistRules? {
        guard problem == nil else { return nil }
        let conditions = rows.map(Self.condition)
        let limit = limited ? SmartLimit(count: Self.count(limitCount) ?? 1, unit: limitUnit, by: limitBy) : nil
        let keepsSeed = original.map { $0.limit == limit && $0.conditions == conditions } ?? false
        return SmartPlaylistRules(match: match, conditions: conditions, limit: limit, seed: keepsSeed ? original?.seed ?? newSeed : newSeed)
    }

    public var cleanedName: String { TrackInfoRules.cleanedText(name) }

    /// A whole number of zero or more in any script's digits, at most six of them, or nil.
    static func count(_ text: String) -> Int? {
        TrackInfoRules.decimalValue(TrackInfoRules.cleanedText(text))
    }

    private static func row(id: Int, _ condition: SmartCondition) -> Row {
        Row(
            id: id, field: condition.field, op: condition.op, text: condition.text ?? "",
            number: condition.number.map { String(Int($0)) } ?? "", upper: condition.upper.map { String(Int($0)) } ?? "",
            unit: condition.unit ?? .days
        )
    }

    private static func condition(_ row: Row) -> SmartCondition {
        switch row.shows {
        case .text: SmartCondition(field: row.field, op: row.op, text: TrackInfoRules.cleanedText(row.text))
        case .number: SmartCondition(field: row.field, op: row.op, number: count(row.number).map(Double.init))
        case .range:
            SmartCondition(field: row.field, op: row.op, number: count(row.number).map(Double.init), upper: count(row.upper).map(Double.init))
        case .period: SmartCondition(field: row.field, op: row.op, number: count(row.number).map(Double.init), unit: row.unit)
        case .nothing: SmartCondition(field: row.field, op: row.op)
        }
    }
}
