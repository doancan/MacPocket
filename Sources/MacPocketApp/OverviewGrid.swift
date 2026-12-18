import CoreGraphics

/// The tiles of Genel Bakış, in order. The clipboard tile is shown only while its module is on.
enum OverviewTile: CaseIterable, Hashable {
    case cpu, gpu, memory, disk, network, connection, power, system
    case keepAwake, clipboard, applications, quickSettings
}

/// Lays the tiles out in rows of `columns`. Every row is full: when the tiles do not fill the last row, its last
/// tile spans the free columns instead of leaving a hole.
enum OverviewGrid {
    struct Cell: Equatable {
        let index: Int
        let span: Int
    }

    static func rows(count: Int, columns: Int) -> [[Cell]] {
        guard count > 0, columns > 0 else { return [] }
        return stride(from: 0, to: count, by: columns).map { start in
            let end = min(start + columns, count)
            return (start..<end).map { index in
                Cell(index: index, span: index == end - 1 ? columns - (end - start) + 1 : 1)
            }
        }
    }

    /// The width of a tile spanning `span` of `columns` equal columns in `total` points; never negative.
    static func width(span: Int, columns: Int, total: CGFloat, spacing: CGFloat) -> CGFloat {
        guard columns > 0 else { return 0 }
        let column = (total - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return max(0, column * CGFloat(span) + spacing * CGFloat(span - 1))
    }
}
