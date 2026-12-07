import Foundation

/// Maps UTF-16 source offsets and ranges from an older Markdown snapshot to a
/// reloaded snapshot so viewport scroll positions and selections stay anchored
/// to the same content when edits occur elsewhere in the document.
public struct SourceOffsetMapper: Sendable {
    private static let maxDiffLines = 4_000

    private struct LineSpan {
        let start: Int
        let end: Int
        let content: ArraySlice<UInt16>
    }

    private let oldUnits: [UInt16]
    private let newUnits: [UInt16]
    private let prefixLength: Int
    private let suffixLength: Int

    public init(from oldText: String, to newText: String) {
        let oldUnits = Array(oldText.utf16)
        let newUnits = Array(newText.utf16)
        self.oldUnits = oldUnits
        self.newUnits = newUnits

        let (prefix, suffix) = Self.commonAffixLengths(
            old: oldUnits[...],
            new: newUnits[...]
        )
        self.prefixLength = prefix
        self.suffixLength = suffix
    }

    public static func mapOffset(_ offset: Int, from oldText: String, to newText: String) -> Int {
        SourceOffsetMapper(from: oldText, to: newText).mapOffset(offset)
    }

    public static func mapRange(_ range: NSRange, from oldText: String, to newText: String) -> NSRange {
        SourceOffsetMapper(from: oldText, to: newText).mapRange(range)
    }

    public func mapOffset(_ rawOffset: Int) -> Int {
        let oldCount = oldUnits.count
        let newCount = newUnits.count
        guard newCount > 0 else { return 0 }

        let offset = min(max(0, rawOffset), oldCount)
        guard oldCount > 0 else { return 0 }

        if offset <= prefixLength {
            return adjustForSurrogateBoundary(min(offset, newCount))
        }
        if offset >= oldCount - suffixLength {
            let shifted = offset + (newCount - oldCount)
            return adjustForSurrogateBoundary(min(max(0, shifted), newCount))
        }

        let oldMidStart = prefixLength
        let oldMidEnd = oldCount - suffixLength
        let newMidStart = prefixLength
        let newMidEnd = newCount - suffixLength

        guard newMidEnd > newMidStart else {
            return adjustForSurrogateBoundary(newMidStart)
        }

        let mapped = mapWithinChangedRegion(
            offset: offset,
            oldRange: oldMidStart..<oldMidEnd,
            newRange: newMidStart..<newMidEnd
        )
        return adjustForSurrogateBoundary(min(max(0, mapped), newCount))
    }

    public func mapRange(_ range: NSRange) -> NSRange {
        let start = mapOffset(range.location)
        guard range.length > 0 else {
            return NSRange(location: start, length: 0)
        }
        let end = mapOffset(range.location + range.length)
        return NSRange(location: start, length: max(0, end - start))
    }

    private func mapWithinChangedRegion(
        offset: Int,
        oldRange: Range<Int>,
        newRange: Range<Int>
    ) -> Int {
        let oldLines = Self.splitLines(in: oldUnits, range: oldRange)
        let newLines = Self.splitLines(in: newUnits, range: newRange)

        guard !oldLines.isEmpty, !newLines.isEmpty else {
            return proportionalMap(offset: offset, oldRange: oldRange, newRange: newRange)
        }

        guard oldLines.count + newLines.count <= Self.maxDiffLines else {
            return proportionalMap(offset: offset, oldRange: oldRange, newRange: newRange)
        }

        let diff = newLines.map(\.content).difference(from: oldLines.map(\.content))
        var removedIndices = Set<Int>()
        var insertedIndices = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let index, _, _):
                removedIndices.insert(index)
            case .insert(let index, _, _):
                insertedIndices.insert(index)
            }
        }

        var oldToNew = [Int: Int]()
        oldToNew.reserveCapacity(oldLines.count - removedIndices.count)
        var newIndex = 0
        for oldIndex in 0..<oldLines.count where !removedIndices.contains(oldIndex) {
            while insertedIndices.contains(newIndex) {
                newIndex += 1
            }
            oldToNew[oldIndex] = newIndex
            newIndex += 1
        }

        let targetLineIndex = Self.lineIndex(containing: offset, in: oldLines)
        if let matchedNewIndex = oldToNew[targetLineIndex] {
            let oldLine = oldLines[targetLineIndex]
            let newLine = newLines[matchedNewIndex]
            let column = offset - oldLine.start
            return min(newLine.start + column, newLine.end)
        }

        var prevOldIndex = targetLineIndex - 1
        while prevOldIndex >= 0, oldToNew[prevOldIndex] == nil {
            prevOldIndex -= 1
        }
        var nextOldIndex = targetLineIndex + 1
        while nextOldIndex < oldLines.count, oldToNew[nextOldIndex] == nil {
            nextOldIndex += 1
        }

        let oldHunkStart = prevOldIndex >= 0 ? oldLines[prevOldIndex].end : oldRange.lowerBound
        let newHunkStart = prevOldIndex >= 0 ? newLines[oldToNew[prevOldIndex]!].end : newRange.lowerBound
        let oldHunkEnd = nextOldIndex < oldLines.count ? oldLines[nextOldIndex].start : oldRange.upperBound
        let newHunkEnd = nextOldIndex < oldLines.count ? newLines[oldToNew[nextOldIndex]!].start : newRange.upperBound

        guard oldHunkEnd > oldHunkStart else { return newHunkStart }
        guard newHunkEnd > newHunkStart else { return newHunkStart }

        let oldSlice = oldUnits[oldHunkStart..<oldHunkEnd]
        let newSlice = newUnits[newHunkStart..<newHunkEnd]
        let (hunkPrefix, hunkSuffix) = Self.commonAffixLengths(old: oldSlice, new: newSlice)
        let localOffset = offset - oldHunkStart
        if localOffset <= hunkPrefix {
            return newHunkStart + localOffset
        }
        if localOffset >= oldSlice.count - hunkSuffix {
            return newHunkStart + localOffset + (newSlice.count - oldSlice.count)
        }
        return proportionalMap(
            offset: offset,
            oldRange: (oldHunkStart + hunkPrefix)..<(oldHunkEnd - hunkSuffix),
            newRange: (newHunkStart + hunkPrefix)..<(newHunkEnd - hunkSuffix)
        )
    }

    private func proportionalMap(offset: Int, oldRange: Range<Int>, newRange: Range<Int>) -> Int {
        guard !oldRange.isEmpty else { return newRange.lowerBound }
        guard !newRange.isEmpty else { return newRange.lowerBound }
        let ratio = Double(offset - oldRange.lowerBound) / Double(oldRange.count)
        let scaled = Int((ratio * Double(newRange.count)).rounded())
        return min(max(newRange.lowerBound, newRange.lowerBound + scaled), newRange.upperBound)
    }

    private func adjustForSurrogateBoundary(_ offset: Int) -> Int {
        guard offset > 0, offset < newUnits.count else { return offset }
        let current = newUnits[offset]
        let previous = newUnits[offset - 1]
        if (0xDC00...0xDFFF).contains(current), (0xD800...0xDBFF).contains(previous) {
            return offset - 1
        }
        return offset
    }

    private static func commonAffixLengths(
        old: ArraySlice<UInt16>,
        new: ArraySlice<UInt16>
    ) -> (prefix: Int, suffix: Int) {
        let maxCommon = min(old.count, new.count)
        var prefix = 0
        while prefix < maxCommon,
              old[old.startIndex + prefix] == new[new.startIndex + prefix] {
            prefix += 1
        }

        let remaining = maxCommon - prefix
        var suffix = 0
        while suffix < remaining,
              old[old.endIndex - 1 - suffix] == new[new.endIndex - 1 - suffix] {
            suffix += 1
        }
        return (prefix, suffix)
    }

    private static func splitLines(in units: [UInt16], range: Range<Int>) -> [LineSpan] {
        guard !range.isEmpty else { return [] }
        var spans: [LineSpan] = []
        var lineStart = range.lowerBound
        var index = range.lowerBound
        while index < range.upperBound {
            if units[index] == 0x0A { // '\n'
                let lineEnd = index + 1
                spans.append(LineSpan(start: lineStart, end: lineEnd, content: units[lineStart..<lineEnd]))
                lineStart = lineEnd
            }
            index += 1
        }
        if lineStart < range.upperBound {
            spans.append(LineSpan(start: lineStart, end: range.upperBound, content: units[lineStart..<range.upperBound]))
        }
        return spans
    }

    private static func lineIndex(containing offset: Int, in lines: [LineSpan]) -> Int {
        var low = 0
        var high = lines.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let span = lines[mid]
            if offset < span.start {
                high = mid - 1
            } else if offset >= span.end {
                low = mid + 1
            } else {
                return mid
            }
        }
        return max(0, min(low, lines.count - 1))
    }
}
