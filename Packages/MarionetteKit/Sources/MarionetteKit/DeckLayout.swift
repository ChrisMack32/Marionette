// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopInteraction

/// Where the Mac keyboard sits on the input deck, and which parts of the deck beside the keys are
/// big enough to work as a trackpad.
///
/// The keys come first: they are laid out at full size, and only room they do not need becomes
/// trackpad. Spare height becomes a band below the keys, or one above and one below when there is
/// enough for both, so a stroke can start with room to go either way. A deck too short for full-size
/// rows has no spare height; if its keys are also much wider than tall, a column at the right takes
/// the excess width, which brings the keys nearer to square.
///
/// All rectangles are in the coordinates of the deck's surface (the deck less its margin), in
/// points, origin top-left. The trackpad alone is the whole surface.
public struct DeckLayout: Sendable, Hashable {
    /// The rows of keys that fit: without the function row on a short deck.
    public var keyboard: MacKeyboardLayout
    public var keys: ViewRect
    /// Each key and where it is: the keyboard drawn and the touches read with the same geometry.
    public var keyFrames: [KeyFrame]
    /// The width of a key one unit wide, with the gap after it, in points.
    public var keyUnit: Double

    public struct KeyFrame: Sendable, Hashable {
        public var key: MacKeyboardLayout.Key
        public var frame: ViewRect
    }
    /// The parts of the surface beside the keys that work as a trackpad: none, one, or a band above
    /// and a band below.
    public var trackpadRegions: [ViewRect]
    /// The button that switches between the keyboard and the trackpad alone. It lies on the trackpad
    /// region nearest the bottom right corner, or in that corner when there is none, so that it stays
    /// where it is when the keys go.
    public var trackpadButton: ViewRect

    /// The tallest a row of keys is drawn; a row of the function keys is ``MacKeyboardLayout/Row/heightFactor`` of it.
    public static let maximumRowHeight = 54.0
    /// The gap between neighbouring keys, and between the keys and a trackpad region.
    public static let keySpacing = 4.0
    /// The least height the keys need to keep the function row.
    static let functionRowMinimumHeight = 250.0
    /// The thinnest band worth touching.
    static let minimumBand = 36.0
    /// The narrowest column worth touching.
    static let minimumColumn = 120.0
    /// Rows at this fraction of full height or less count as squeezed.
    static let squeezedRows = 0.92
    /// How much wider than tall a key's cell has to be before a column is taken from the keys' width.
    static let wideKeyRatio = 1.25
    /// The width of a key's cell, as a multiple of its height, that a column leaves the keys with.
    static let columnKeyRatio = 1.1

    public init(in size: ViewSize) {
        let gap = Self.keySpacing
        let whole = ViewRect(size: ViewSize(width: max(0, size.width), height: max(0, size.height)))
        let keyboard = whole.height >= Self.functionRowMinimumHeight ? MacKeyboardLayout.ansi : .ansiCompact
        let weights = keyboard.rows.reduce(0) { $0 + $1.heightFactor }
        let gaps = gap * Double(keyboard.rows.count - 1)
        let fullHeight = Self.maximumRowHeight * weights + gaps
        self.keyboard = keyboard

        let spare = whole.height - fullHeight
        if spare / 2 - gap >= Self.minimumBand {
            keys = ViewRect(x: 0, y: (spare / 2).rounded(), width: whole.width, height: fullHeight)
            trackpadRegions = [
                ViewRect(x: 0, y: 0, width: whole.width, height: keys.minY - gap),
                ViewRect(x: 0, y: keys.maxY + gap, width: whole.width, height: whole.height - keys.maxY - gap),
            ]
        } else if spare - gap >= Self.minimumBand {
            keys = ViewRect(x: 0, y: 0, width: whole.width, height: fullHeight)
            trackpadRegions = [ViewRect(x: 0, y: keys.maxY + gap, width: whole.width, height: whole.height - keys.maxY - gap)]
        } else {
            keys = whole
            trackpadRegions = []
            let rowUnit = (whole.height - gaps) / weights
            let keyUnit = (whole.width + gap) / keyboard.unitWidth
            if rowUnit > 0, rowUnit <= Self.maximumRowHeight * Self.squeezedRows, keyUnit / rowUnit > Self.wideKeyRatio {
                let keysWidth = (rowUnit * Self.columnKeyRatio * keyboard.unitWidth - gap).rounded()
                let column = whole.width - keysWidth - gap
                if column >= Self.minimumColumn {
                    keys.width = keysWidth
                    trackpadRegions = [ViewRect(x: keys.maxX + gap, y: 0, width: column, height: whole.height)]
                }
            }
        }

        (keyFrames, keyUnit) = Self.frames(of: keyboard, in: keys)

        let home = trackpadRegions.last ?? whole
        let margin = min(8.0, max(2, (home.height - 32) / 2))
        let height = min(40, home.height - 2 * margin)
        let width = min(52, home.width - 2 * margin)
        trackpadButton = ViewRect(
            x: home.maxX - margin - width,
            y: home.height < 60 ? home.midY - height / 2 : home.maxY - margin - height,
            width: max(0, width),
            height: max(0, height)
        )
    }

    /// Rows as tall as the height allows up to ``maximumRowHeight``, keys as wide as the width
    /// allows, both centred in `rect` with ``keySpacing`` between them.
    private static func frames(of keyboard: MacKeyboardLayout, in rect: ViewRect) -> ([KeyFrame], Double) {
        let gap = keySpacing
        let unit = max(1, (rect.width + gap) / keyboard.unitWidth)
        let weights = keyboard.rows.reduce(0) { $0 + $1.heightFactor }
        let rowUnit = max(1, (rect.height - gap * Double(keyboard.rows.count - 1)) / weights)
        let heights = keyboard.rows.map { min(maximumRowHeight, rowUnit * $0.heightFactor) }
        var y = rect.y + (rect.height - (heights.reduce(0, +) + gap * Double(heights.count - 1))) / 2
        var frames: [KeyFrame] = []
        for (row, height) in zip(keyboard.rows, heights) {
            let width = unit * row.keys.reduce(0) { $0 + $1.width } - gap
            var x = rect.x + (rect.width - width) / 2
            for key in row.keys {
                let keyWidth = max(1, unit * key.width - gap)
                frames.append(KeyFrame(key: key, frame: ViewRect(x: x, y: y, width: keyWidth, height: height)))
                x += keyWidth + gap
            }
            y += height + gap
        }
        return (frames, unit)
    }
}
