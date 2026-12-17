import SwiftUI

/// The "Build the word" answer area: one cell per letter, the tiles to tap, Clear and Check.
/// After the check it shows the cells only, marked right or wrong.
struct LetterTilesAnswer: View {
    let puzzle: LetterTilesPuzzle
    @Binding var placements: [Int: Int]
    let isChecked: Bool
    let onCheck: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var cellWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .title2) private var cellHeight: CGFloat = 52
    @ScaledMetric(relativeTo: .title2) private var tileWidth: CGFloat = 48

    private var nextEmptyCell: Int? { puzzle.slotCells.first { placements[$0] == nil } }

    var body: some View {
        VStack(spacing: AppSpacing.xl) {
            WrapLayout(spacing: AppSpacing.xs, wordSpacing: AppSpacing.l) {
                ForEach(puzzle.cells.indices, id: \.self) { index in
                    // Spaces only separate words: the layout adds the gap.
                    if !puzzle.cells[index].character.isWhitespace {
                        cell(at: index).word(puzzle.cells[..<index].filter { $0.character.isWhitespace }.count)
                    }
                }
            }
            if !isChecked {
                WrapLayout(spacing: AppSpacing.xs) {
                    ForEach(puzzle.tiles.indices, id: \.self) { tile(at: $0) }
                }
                Button { placements = [:] } label: {
                    Text("Clear")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.appAccentText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(placements.isEmpty)
                .accessibilityIdentifier("letterTilesClear")
                Button(action: onCheck) { Text("Check") }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!puzzle.isComplete(placements))
                    .accessibilityIdentifier("listeningCheckButton")
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: placements)
    }

    // MARK: Cells

    private func ordinal(of cell: Int) -> Int { (puzzle.slotCells.firstIndex(of: cell) ?? 0) + 1 }

    private func slotLabel(_ cell: Int) -> String {
        let n = ordinal(of: cell), m = puzzle.slotCount
        guard let tile = placements[cell] else { return String(localized: "Letter \(n) of \(m), empty") }
        return String(localized: "Letter \(n) of \(m): \(String(puzzle.tiles[tile]))")
    }

    @ViewBuilder
    private func cell(at index: Int) -> some View {
        let cell = puzzle.cells[index]
        if !cell.isSlot {
            Text(verbatim: String(cell.character))
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.appInk)
                .frame(minWidth: cellWidth / 2, minHeight: cellHeight)
        } else {
            slot(at: index)
        }
    }

    private func slot(at index: Int) -> some View {
        let filled = placements[index] != nil
        let correct = puzzle.isSlotCorrect(index, placements)
        let shape = RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
        let box = Text(verbatim: placements[index].map { String(puzzle.tiles[$0]) } ?? "")
            .font(.title2.weight(.bold))
            .foregroundStyle(inkColor(correct: correct))
            .strikethrough(isChecked && !correct)
            .frame(width: cellWidth, height: cellHeight)
            .background(slotFill(filled: filled, correct: correct), in: shape)
            .overlay { slotStroke(index, filled: filled, correct: correct, shape: shape) }
            .contentShape(shape)
        // Only a filled, unchecked cell acts; the others are plain elements (no "dimmed" in VoiceOver).
        return Group {
            if filled && !isChecked {
                Button { placements[index] = nil } label: { box }
                    .buttonStyle(.plain)
                    .accessibilityHint("Returns the letter to the tiles")
            } else {
                box.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel(slotLabel(index))
        .accessibilityValue(isChecked ? (correct ? Text("Correct answer") : Text("Wrong answer")) : Text(verbatim: ""))
        .accessibilityIdentifier("letterSlot-\(ordinal(of: index))")
    }

    private func inkColor(correct: Bool) -> Color {
        if !isChecked { return .appInk }
        return correct ? .appMastery : .appError
    }

    private func slotFill(filled: Bool, correct: Bool) -> Color {
        guard filled else { return .clear }
        guard isChecked else { return .cardBackground }
        return correct ? .appMasterySurface : .appErrorSurface
    }

    @ViewBuilder
    private func slotStroke(_ index: Int, filled: Bool, correct: Bool, shape: RoundedRectangle) -> some View {
        if isChecked {
            shape.strokeBorder(correct ? Color.appMastery : Color.appError, lineWidth: 1.5)
        } else if filled {
            shape.strokeBorder(Color.appCardEdge, lineWidth: 1)
        } else if index == nextEmptyCell {
            shape.strokeBorder(Color.appAccentStrong, lineWidth: 2)
        } else {
            shape.strokeBorder(Color.subtleText, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }

    // MARK: Tiles

    private func tile(at index: Int) -> some View {
        let letter = puzzle.tiles[index]
        let occurrence = puzzle.tiles[..<index].filter { $0 == letter }.count
        let used = placements.values.contains(index)
        let shape = RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
        return Button {
            let before = placements
            placements = puzzle.placing(tile: index, in: before)
            if let cell = placements.keys.first(where: { before[$0] == nil }) {
                AccessibilityNotification.Announcement(slotLabel(cell)).post()
            }
        } label: {
            Text(verbatim: String(letter))
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color.appInk)
                .padding(.horizontal, AppSpacing.s)
                .frame(minWidth: tileWidth, minHeight: cellHeight)
                .background(Color.cardBackground, in: shape)
                .overlay { shape.strokeBorder(Color.appCardEdge, lineWidth: 1) }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(used)
        .opacity(used ? 0.3 : 1)
        .accessibilityLabel(Text(verbatim: String(letter)))
        .accessibilityHint("Puts the letter in the next empty cell")
        .accessibilityIdentifier("letterTile-\(letter)-\(occurrence)")
    }
}

/// Rows of subviews at their ideal size, each row centered. Subviews tagged with the same `word`
/// stay together on one row; `wordSpacing` separates words, `spacing` separates the rest.
// shortcut: a word wider than the row still wraps mid-word; upgrade if long single words read badly.
private struct WordKey: LayoutValueKey { static let defaultValue: Int? = nil }

private extension View {
    func word(_ id: Int) -> some View { layoutValue(key: WordKey.self, value: id) }
}

private struct WrapLayout: Layout {
    let spacing: CGFloat
    var wordSpacing: CGFloat? = nil

    private func gap(_ subviews: Subviews, _ a: Int, _ b: Int) -> CGFloat {
        let id = subviews[a][WordKey.self]
        return id != nil && id == subviews[b][WordKey.self] ? spacing : (wordSpacing ?? spacing)
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[Int]] {
        var words: [[Int]] = []
        for index in subviews.indices {
            if let id = subviews[index][WordKey.self], let last = words.last?.last,
               subviews[last][WordKey.self] == id {
                words[words.count - 1].append(index)
            } else {
                words.append([index])
            }
        }
        var rows: [[Int]] = [[]]
        var x: CGFloat = 0
        for word in words {
            let widths = word.map { subviews[$0].sizeThatFits(.unspecified).width }
            if x > 0, x + widths.reduce(0, +) + spacing * CGFloat(word.count - 1) > width {
                rows.append([])
                x = 0
            }
            for (offset, index) in word.enumerated() {
                if x > 0, x + widths[offset] > width { rows.append([]); x = 0 }
                rows[rows.count - 1].append(index)
                x += widths[offset] + (offset + 1 < word.count ? spacing : (wordSpacing ?? spacing))
            }
        }
        return rows
    }

    private func rowWidth(_ row: [Int], _ subviews: Subviews) -> CGFloat {
        var total: CGFloat = 0
        for (offset, index) in row.enumerated() {
            total += subviews[index].sizeThatFits(.unspecified).width
            if offset + 1 < row.count { total += gap(subviews, index, row[offset + 1]) }
        }
        return total
    }

    private func rowHeight(_ row: [Int], _ subviews: Subviews) -> CGFloat {
        row.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(subviews, width: width)
        let widest = rows.map { rowWidth($0, subviews) }.max() ?? 0
        let height = rows.map { rowHeight($0, subviews) }.reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: min(widest, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.midX - rowWidth(row, subviews) / 2
            for (offset, index) in row.enumerated() {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += subviews[index].sizeThatFits(.unspecified).width
                if offset + 1 < row.count { x += gap(subviews, index, row[offset + 1]) }
            }
            y += rowHeight(row, subviews) + spacing
        }
    }
}
