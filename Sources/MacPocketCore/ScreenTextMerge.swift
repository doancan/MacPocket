import CoreGraphics

/// Puts the words read from overlapping parts of a large picture together, each once.
///
/// Neighbouring tiles see the words between them twice, and one may see only a piece of a word that runs over its
/// edge. A word is taken from the tile whose cell it is in, unless that tile's edge cuts it: then from one that shows
/// it whole. All rectangles are in pixels of the whole picture, origin top-left.
struct ScreenTextMerge {
    struct Word: Equatable {
        let text: String
        let box: CGRect
    }

    struct Tile: Equatable {
        /// The part whose words this tile reports: cells cover the picture without overlapping.
        let cell: CGRect
        /// What Vision is given: the cell with some of its surroundings.
        let area: CGRect

        fileprivate func distance(to word: CGRect) -> CGFloat {
            max(cell.minX - word.midX, word.midX - cell.maxX, cell.minY - word.midY, word.midY - cell.maxY, 0)
        }

        /// How far a word stays from the edges of the tile that are not also the picture's; negative past one.
        fileprivate func clearance(of word: CGRect, in picture: CGRect) -> CGFloat {
            [area.minX > picture.minX ? word.minX - area.minX : .infinity, area.maxX < picture.maxX ? area.maxX - word.maxX : .infinity,
             area.minY > picture.minY ? word.minY - area.minY : .infinity, area.maxY < picture.maxY ? area.maxY - word.maxY : .infinity].min()!
        }
    }

    private struct Taken {
        let word: Word
        let tile: Int
        /// The last tile a second copy came from; one copy of a word is expected from each.
        var copiedBy: Int?
    }

    /// More than two tiles' boxes for one word differ: Vision places a word in its line only roughly.
    private static let tolerance: CGFloat = 20

    let tiles: [Tile]
    private let picture: CGRect
    private var taken: [Taken] = []
    /// Neighbouring words of one line from one tile.
    private(set) var runs: [[Word]] = []
    /// Words a tile's edge may cut.
    private var pieces: [Word] = []

    init(size: CGSize) {
        picture = CGRect(origin: .zero, size: size)
        tiles = Self.tiles(for: size)
    }

    /// Adds a line's words as `tiles[index]` shows them, left to right.
    mutating func add(_ line: [Word], from index: Int) {
        append(line, from: index) { merge, word in
            guard merge.tiles[index].clearance(of: word.box, in: merge.picture) >= Self.tolerance else {
                merge.pieces.append(word)
                return false
            }
            return merge.isOwner(index, of: word.box)
        }
    }

    /// The areas to read once more for words no tile shows whole, such as a headline wider than two tiles share.
    /// Each is a tile's size around the largest piece left; call after every tile was added.
    mutating func areasForCutWords() -> [CGRect] {
        let missing = pieces.filter { piece in !taken.contains { Self.areCopies($0.word, piece) } }
        pieces = missing.sorted { $0.box.width * $0.box.height > $1.box.width * $1.box.height }
        var areas: [CGRect] = []
        for piece in pieces where !areas.contains(where: { $0.contains(piece.box) }) {
            let size = CGSize(width: min(Self.tileSize.width, picture.width), height: min(Self.tileSize.height, picture.height))
            let x = min(max(piece.box.midX - size.width / 2, 0), picture.width - size.width)
            let y = min(max(piece.box.midY - size.height / 2, 0), picture.height - size.height)
            areas.append(CGRect(origin: CGPoint(x: x.rounded(.down), y: y.rounded(.down)), size: size))
        }
        return areas
    }

    /// Adds a line's words from one of `areasForCutWords`: only those that complete a piece.
    mutating func add(_ line: [Word], completingIn area: CGRect, number: Int) {
        let shown = Tile(cell: area, area: area)
        append(line, from: tiles.count + number) { merge, word in
            shown.clearance(of: word.box, in: merge.picture) >= Self.tolerance && merge.pieces.contains { Self.cover($0.box, word.box) }
        }
    }

    /// Takes the pieces that no reading completed, the largest of each word, rather than losing them.
    mutating func finish() {
        for piece in pieces where !taken.contains(where: { Self.areCopies($0.word, piece) }) {
            taken.append(Taken(word: piece, tile: -1))
            runs.append([piece])
        }
        pieces = []
    }

    private mutating func append(_ line: [Word], from source: Int, where accepts: (inout ScreenTextMerge, Word) -> Bool) {
        var run: [Word] = []
        for word in line {
            if accepts(&self, word), !isCopy(word, from: source) {
                taken.append(Taken(word: word, tile: source))
                run.append(word)
            } else if !run.isEmpty {
                runs.append(run)
                run = []
            }
        }
        if !run.isEmpty { runs.append(run) }
    }

    /// Whether no other tile that surely shows the word whole is nearer to it. Both tiles own a word right on the seam.
    private func isOwner(_ index: Int, of word: CGRect) -> Bool {
        let nearest = tiles.filter { $0.clearance(of: word, in: picture) >= 2 * Self.tolerance }.map { $0.distance(to: word) }.min()
        return nearest.map { tiles[index].distance(to: word) <= $0 + Self.tolerance } ?? true
    }

    /// Whether another source already gave this word. Each word taken answers for one copy per source, so equal short
    /// words side by side ("0 0 0") stay as many as they are.
    private mutating func isCopy(_ word: Word, from source: Int) -> Bool {
        let match = taken.indices.filter { index in
            let other = taken[index]
            guard other.tile != source, other.copiedBy != source else { return false }
            return Self.areCopies(other.word, word)
        }.min { Self.offset(taken[$0].word.box, word.box) < Self.offset(taken[$1].word.box, word.box) }
        guard let match else { return false }
        taken[match].copiedBy = source
        return true
    }

    /// Whether the boxes share more than half of the smaller one.
    private static func cover(_ first: CGRect, _ second: CGRect) -> Bool {
        let shared = first.intersection(second)
        return shared.width * shared.height > 0.5 * min(first.width * first.height, second.width * second.height)
    }

    /// Whether two boxes can be one word on the screen. A short word's boxes may not even touch, so there the text decides.
    private static func areCopies(_ first: Word, _ second: Word) -> Bool {
        cover(first.box, second.box) || (first.text == second.text && abs(first.box.midX - second.box.midX) <= tolerance
            && abs(first.box.midY - second.box.midY) < 0.5 * max(first.box.height, second.box.height))
    }

    private static func offset(_ first: CGRect, _ second: CGRect) -> CGFloat { abs(first.midX - second.midX) + abs(first.midY - second.midY) }

    // MARK: Tiles

    /// The largest picture Vision reads 12-pixel letters in reliably (measured on macOS 27).
    static let tileSize = CGSize(width: 1_200, height: 1_000)
    /// The least two neighbouring tiles share: wide enough for a long word, high enough for a headline.
    private static let tileOverlap = CGSize(width: 400, height: 200)

    static func tiles(for size: CGSize) -> [Tile] {
        /// Tiles of one length spread evenly, with the cells meeting in the middle of what two tiles share.
        func spans(_ length: CGFloat, tile: CGFloat, overlap: CGFloat) -> [(cell: ClosedRange<CGFloat>, area: ClosedRange<CGFloat>)] {
            guard length > tile else { return [(0...length, 0...length)] }
            let count = Int(((length - overlap) / (tile - overlap)).rounded(.up))
            let starts = (0..<count).map { ((length - tile) * CGFloat($0) / CGFloat(count - 1)).rounded() }
            let seams = zip(starts, starts.dropFirst()).map { (($0 + tile + $1) / 2).rounded() }
            return starts.indices.map { index in
                ((index == 0 ? 0 : seams[index - 1])...(index == count - 1 ? length : seams[index]), starts[index]...(starts[index] + tile))
            }
        }
        func rect(_ x: ClosedRange<CGFloat>, _ y: ClosedRange<CGFloat>) -> CGRect {
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        }
        let columns = spans(size.width, tile: tileSize.width, overlap: tileOverlap.width)
        return spans(size.height, tile: tileSize.height, overlap: tileOverlap.height).flatMap { row in
            columns.map { Tile(cell: rect($0.cell, row.cell), area: rect($0.area, row.area)) }
        }
    }
}
