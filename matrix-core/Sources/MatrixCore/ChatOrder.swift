/// Unknown times travel with the preceding timed row. Leading unknowns stay first.
/// The inherited time is only a sort key, never a timestamp for display or chat actions.
func inMessageOrder<T>(_ rows: [T], time: (T) -> UInt64) -> [T] {
    var above = UInt64.max
    let keys = rows.map { row in
        let t = time(row)
        if t > 0 { above = t }
        return above
    }
    return rows.indices.sorted { a, b in
        keys[a] == keys[b] ? a < b : keys[a] > keys[b]
    }.map { rows[$0] }
}
