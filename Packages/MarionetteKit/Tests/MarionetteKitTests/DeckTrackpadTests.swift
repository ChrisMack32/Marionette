// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MarionetteKit

/// The deck's surface in each layout, in points: the deck less the margin around the surface.
private enum Surface {
    static let duoLaptopPose = ViewSize(width: 657, height: 420)
    static let duoOpenUpright = ViewSize(width: 657, height: 366)
    static let duoOpenOnItsSide = ViewSize(width: 939, height: 283)
    static let duoClosedUpright = ViewSize(width: 454, height: 274)
    static let duoClosedOnItsSide = ViewSize(width: 666, height: 256)
    static let iPadUpright = ViewSize(width: 1012, height: 366)
    static let iPadOnItsSide = ViewSize(width: 1354, height: 366)
    static let iPhoneUpright = ViewSize(width: 381, height: 350)
    static let iPhoneOnItsSide = ViewSize(width: 840, height: 256)

    static let all = [
        duoLaptopPose, duoOpenUpright, duoOpenOnItsSide, duoClosedUpright, duoClosedOnItsSide,
        iPadUpright, iPadOnItsSide, iPhoneUpright, iPhoneOnItsSide,
    ]
}

private func intersects(_ a: ViewRect, _ b: ViewRect) -> Bool {
    a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
}

/// The height of a full row of keys, and the width of a one-unit key's cell, in `layout`.
private func cell(of layout: DeckLayout) -> (width: Double, height: Double) {
    let weights = layout.keyboard.rows.reduce(0) { $0 + $1.heightFactor }
    let gaps = DeckLayout.keySpacing * Double(layout.keyboard.rows.count - 1)
    return (
        (layout.keys.width + DeckLayout.keySpacing) / layout.keyboard.unitWidth,
        min(DeckLayout.maximumRowHeight, (layout.keys.height - gaps) / weights)
    )
}

@Suite struct DeckLayoutTests {
    @Test func withRoomAboveAndBelowTheKeysBothBandsAreTrackpad() {
        let size = Surface.duoLaptopPose
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.count == 2)
        let above = layout.trackpadRegions[0], below = layout.trackpadRegions[1]
        #expect(above.minY == 0 && above.maxY < layout.keys.minY)
        #expect(below.minY > layout.keys.maxY && below.maxY == size.height)
        #expect(abs(above.height - below.height) <= 1, "the keys stay in the middle")
        #expect(above.width == size.width && below.width == size.width)
        #expect(cell(of: layout).height == DeckLayout.maximumRowHeight)
    }

    @Test(arguments: [Surface.iPadUpright, Surface.iPadOnItsSide, Surface.duoOpenUpright])
    func withRoomForOneBandTheKeysMoveUpAndItLiesBelowThem(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.count == 1)
        let band = layout.trackpadRegions[0]
        #expect(layout.keys.minY == 0)
        #expect(band.minY > layout.keys.maxY && band.maxY == size.height && band.width == size.width)
        #expect(band.height >= DeckLayout.minimumBand)
        #expect(cell(of: layout).height == DeckLayout.maximumRowHeight)
        #expect(layout.keys.width == size.width, "the keys keep the whole width")
    }

    @Test(arguments: [Surface.iPhoneOnItsSide, Surface.duoOpenOnItsSide])
    func aShortWideDeckGivesItsExcessWidthToAColumn(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.count == 1)
        let column = layout.trackpadRegions[0]
        #expect(column.minX > layout.keys.maxX && column.maxX == size.width && column.height == size.height)
        #expect(column.width >= DeckLayout.minimumColumn)
        // The rows are as tall as without the column, and the keys nearer to square.
        let whole = (width: (size.width + DeckLayout.keySpacing) / layout.keyboard.unitWidth, height: cell(of: layout).height)
        let narrowed = cell(of: layout)
        #expect(whole.width / whole.height > DeckLayout.wideKeyRatio)
        #expect(narrowed.width / narrowed.height < whole.width / whole.height)
        #expect(narrowed.width >= narrowed.height)
    }

    @Test(arguments: [Surface.iPhoneUpright, Surface.duoClosedUpright, Surface.duoClosedOnItsSide])
    func aDeckWithNothingToSpareIsAllKeys(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.trackpadRegions.isEmpty)
        #expect(layout.keys == ViewRect(size: size))
    }

    @Test(arguments: Surface.all)
    func everythingLiesOnTheSurfaceAndNothingOverlapsTheKeys(size: ViewSize) {
        let layout = DeckLayout(in: size)
        let surface = ViewRect(size: size)
        func isInside(_ rect: ViewRect) -> Bool {
            rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= surface.maxX + 0.001 && rect.maxY <= surface.maxY + 0.001
        }
        #expect(isInside(layout.keys))
        #expect(isInside(layout.trackpadButton))
        #expect(layout.trackpadButton.width >= 44 && layout.trackpadButton.height >= 28)
        for region in layout.trackpadRegions {
            #expect(isInside(region))
            #expect(!intersects(region, layout.keys))
        }
        if let home = layout.trackpadRegions.last {
            #expect(home.contains(layout.trackpadButton.center), "the button lies on the trackpad")
            #expect(!intersects(layout.trackpadButton, layout.keys))
        }
    }

    @Test func aShortDeckDropsTheFunctionRow() {
        #expect(DeckLayout(in: ViewSize(width: 657, height: 250)).keyboard == .ansi)
        #expect(DeckLayout(in: ViewSize(width: 657, height: 249)).keyboard == .ansiCompact)
    }

    /// A key on an iPad is already close to a real one's width; a column would only take from it.
    @Test(arguments: [
        ViewSize(width: 1012, height: 366), ViewSize(width: 1354, height: 366),
        ViewSize(width: 822, height: 366), ViewSize(width: 1182, height: 366),
        ViewSize(width: 732, height: 366), ViewSize(width: 1121, height: 322),
    ])
    func noIPadFillingItsScreenGetsAColumn(size: ViewSize) {
        let layout = DeckLayout(in: size)
        #expect(layout.keys.width == size.width)
    }
}

@Suite struct DeckTouchRecognizerTests {
    /// The deck of an iPhone Duo folded like a laptop: bands above and below the keys.
    private let layout = DeckLayout(in: ViewSize(width: 657, height: 420))

    private func recognizer(showsKeys: Bool = true) -> DeckTouchRecognizer {
        var recognizer = DeckTouchRecognizer()
        recognizer.regions = layout.trackpadRegions
        recognizer.keys = layout.keys
        recognizer.keyFrames = layout.keyFrames
        recognizer.keyUnit = layout.keyUnit
        recognizer.showsKeys = showsKeys
        return recognizer
    }

    private func frame(_ id: String) -> ViewRect {
        layout.keyFrames.first { $0.key.id == id }!.frame
    }

    private func on(_ id: String, dx: Double = 0, dy: Double = 0) -> ViewPoint {
        frame(id).center + ViewVector(dx: dx, dy: dy)
    }

    private func sample(_ phase: TouchSample.Phase, _ point: ViewPoint, at time: Double, finger id: Int = 1) -> TouchSample {
        TouchSample(id: id, phase: phase, location: point, timestamp: time)
    }

    private func send(_ recognizer: inout DeckTouchRecognizer, _ samples: TouchSample...) -> [DeckTouchRecognizer.Effect] {
        recognizer.admit(samples, tapSlop: 10, hitTested: true)
    }

    /// The keys among `effects`, as "down a", "up a" and "tap leftCommand".
    private func keys(_ effects: [DeckTouchRecognizer.Effect]) -> [String] {
        effects.compactMap { effect in
            switch effect {
            case .keyDown(let key): "down \(key.id)"
            case .keyUp(let key): "up \(key.id)"
            case .modifierTapped(let key): "tap \(key.id)"
            case .trackpad: nil
            }
        }
    }

    private func trackpad(_ effects: [DeckTouchRecognizer.Effect]) -> [TouchSample] {
        effects.flatMap { effect -> [TouchSample] in
            if case .trackpad(let samples) = effect { samples } else { [] }
        }
    }

    // MARK: Typing

    @Test func aKeyGoesDownAndUpWhenItsFingerLifts() {
        var deck = recognizer()
        #expect(send(&deck, sample(.began, on("a"), at: 0)).isEmpty, "nothing is sent while it could still be the trackpad")
        #expect(deck.pressedKeys == ["a"])
        #expect(keys(send(&deck, sample(.ended, on("a"), at: 0.1))) == ["down a", "up a"])
        #expect(deck.pressedKeys.isEmpty)
    }

    @Test func aFingerThatWobblesOnItsKeyStillTypesIt() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0))
        #expect(send(&deck, sample(.moved, on("a", dx: 8, dy: 6), at: 0.05)).isEmpty)
        #expect(keys(send(&deck, sample(.ended, on("a", dx: 8, dy: 6), at: 0.1))) == ["down a", "up a"])
    }

    @Test func aFingerHeldStillHoldsItsKeyAndStaysAKey() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0))
        #expect(deck.nextDeadline == DeckTouchRecognizer.holdDelay)
        #expect(deck.advance(to: 0.2).isEmpty)
        #expect(keys(deck.advance(to: 0.3)) == ["down a"])
        #expect(deck.nextDeadline == nil)
        let slid = send(&deck, sample(.moved, on("a", dx: 120), at: 0.5))
        #expect(slid.isEmpty, "a key that is held does not become the trackpad")
        #expect(deck.growth == 0)
        #expect(keys(send(&deck, sample(.ended, on("a", dx: 120), at: 0.6))) == ["up a"])
    }

    @Test func overlappingKeysGoDownInTheOrderTheyWereTouched() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("s"), at: 0.05, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("s"), at: 0.08, finger: 2))) == ["down a", "down s", "up s"])
        #expect(keys(send(&deck, sample(.ended, on("a"), at: 0.1, finger: 1))) == ["up a"])
    }

    @Test func aModifierHeldWhileALetterIsTappedGoesFirst() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftCommand"), at: 0, finger: 1))
        #expect(deck.nextDeadline == nil, "a modifier latches on a tap; it is never held")
        _ = send(&deck, sample(.began, on("c"), at: 0.4, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("c"), at: 0.45, finger: 2))) == ["tap leftCommand", "down c", "up c"])
        #expect(keys(send(&deck, sample(.ended, on("leftCommand"), at: 0.5, finger: 1))).isEmpty)
    }

    @Test func aModifierTappedAloneLatchesWhenItLifts() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftShift"), at: 0))
        #expect(keys(send(&deck, sample(.ended, on("leftShift"), at: 0.1))) == ["tap leftShift"])
    }

    @Test func aTouchBetweenTwoKeysTypesNothing() {
        var deck = recognizer()
        let gap = ViewPoint(x: frame("a").maxX + DeckLayout.keySpacing / 2, y: frame("a").midY)
        _ = send(&deck, sample(.began, gap, at: 0))
        #expect(send(&deck, sample(.ended, gap, at: 0.1)).isEmpty)
    }

    @Test func aCancelledTouchOnAKeyTypesNothingAndAResetLetsHeldKeysGo() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("a"), at: 0, finger: 1))
        #expect(send(&deck, sample(.cancelled, on("a"), at: 0.1, finger: 1)).isEmpty)
        _ = send(&deck, sample(.began, on("b"), at: 1, finger: 2))
        _ = deck.advance(to: 1.3)
        #expect(keys(deck.reset()) == ["up b"])
        #expect(send(&deck, sample(.ended, on("b"), at: 1.5, finger: 2)).isEmpty)
    }

    // MARK: The trackpad from the keys

    @Test func aFingerThatSlidesFromAKeyIsTheTrackpadsAndTypesNothing() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("g"), at: 0))
        #expect(send(&deck, sample(.moved, on("g", dx: layout.keyUnit * 0.8), at: 0.05)).isEmpty, "less than a key's width is a sloppy tap")
        let effects = send(&deck, sample(.moved, on("g", dx: layout.keyUnit + 4), at: 0.1))
        #expect(keys(effects).isEmpty)
        #expect(trackpad(effects) == [sample(.began, on("g", dx: layout.keyUnit + 4), at: 0.1)], "the trackpad starts where the finger is")
        #expect(deck.growth == 1)
        #expect(deck.pressedKeys.isEmpty)
        #expect(trackpad(send(&deck, sample(.moved, on("g", dx: 80), at: 0.15))).map(\.phase) == [.moved])
        let lift = send(&deck, sample(.ended, on("g", dx: 80), at: 0.2))
        #expect(trackpad(lift).map(\.phase) == [.ended] && keys(lift).isEmpty)
        #expect(deck.growth == 0)
    }

    @Test func twoFingersMovingOnTheKeysAreTheTrackpads() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("j"), at: 0.02, finger: 2))
        let effects = send(&deck,
            sample(.moved, on("f", dy: 12), at: 0.1, finger: 1),
            sample(.moved, on("j", dy: 12), at: 0.1, finger: 2))
        #expect(keys(effects).isEmpty)
        #expect(Set(trackpad(effects).map(\.id)) == [1, 2])
        #expect(trackpad(effects).allSatisfy { $0.phase == .began })
        #expect(deck.growth == 1)
    }

    @Test func oneFingerMovingALittleBesideAnotherIsStillTyping() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("j"), at: 0.02, finger: 2))
        #expect(send(&deck, sample(.moved, on("j", dy: 12), at: 0.08, finger: 2)).isEmpty)
        #expect(keys(send(&deck, sample(.ended, on("f"), at: 0.1, finger: 1))) == ["down f", "up f"])
        #expect(keys(send(&deck, sample(.ended, on("j", dy: 12), at: 0.12, finger: 2))) == ["down j", "up j"])
    }

    /// Holding Space while dragging pans in many Mac apps.
    @Test func aHeldKeyStaysDownWhileAnotherFingerSlidesAsTheTrackpad() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("space"), at: 0, finger: 1))
        #expect(keys(deck.advance(to: 0.3)) == ["down space"])
        _ = send(&deck, sample(.began, on("g"), at: 0.6, finger: 2))
        let slid = send(&deck, sample(.moved, on("g", dx: 60), at: 0.65, finger: 2))
        #expect(keys(slid).isEmpty && trackpad(slid).map(\.phase) == [.began])
        #expect(deck.pressedKeys == ["space"])
        _ = send(&deck, sample(.ended, on("g", dx: 60), at: 0.8, finger: 2))
        #expect(keys(send(&deck, sample(.ended, on("space"), at: 0.9, finger: 1))) == ["up space"])
    }

    @Test func aSlideFromBetweenTwoKeysIsTheTrackpads() {
        var deck = recognizer()
        let gap = ViewPoint(x: frame("a").maxX + DeckLayout.keySpacing / 2, y: frame("a").midY)
        _ = send(&deck, sample(.began, gap, at: 0))
        #expect(trackpad(send(&deck, sample(.moved, gap + ViewVector(dx: 60, dy: 0), at: 0.1))).map(\.phase) == [.began])
    }

    @Test func aSlowDragFromAKeyIsNeverHeldAndBecomesTheTrackpads() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0))
        _ = send(&deck, sample(.moved, on("f", dx: 15), at: 0.1))
        #expect(deck.nextDeadline == nil, "a finger that has moved is not holding its key")
        #expect(deck.advance(to: 0.3).isEmpty)
        #expect(send(&deck, sample(.moved, on("f", dx: 20), at: 0.35)).isEmpty)
        let effects = send(&deck, sample(.moved, on("f", dx: DeckTouchRecognizer.minimumSlide + 2), at: 0.45))
        #expect(keys(effects).isEmpty && trackpad(effects).map(\.phase) == [.began])
    }

    @Test func aFingerThatWandersOnItsKeyAndLiftsLateSendsNothing() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0))
        _ = send(&deck, sample(.moved, on("f", dx: 14), at: 0.1))
        #expect(send(&deck, sample(.ended, on("f", dx: 14), at: 0.5)).isEmpty)
    }

    /// A modifier is held for as long as its chord takes, and drifts meanwhile.
    @Test func aHeldModifierAndAWobblingTapAreStillTyping() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("leftShift"), at: 0, finger: 1))
        _ = send(&deck, sample(.moved, on("leftShift", dx: 12), at: 0.5, finger: 1))
        _ = send(&deck, sample(.began, on("a"), at: 0.6, finger: 2))
        let wobble = send(&deck,
            sample(.moved, on("leftShift", dx: 14), at: 0.65, finger: 1),
            sample(.moved, on("a", dx: 11), at: 0.65, finger: 2))
        #expect(wobble.isEmpty && deck.growth == 0)
        #expect(keys(send(&deck, sample(.ended, on("a", dx: 11), at: 0.7, finger: 2))) == ["tap leftShift", "down a", "up a"])
    }

    @Test func fingersThatMovedAtDifferentTimesAreNotMovingTogether() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("f"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("j"), at: 0.01, finger: 2))
        #expect(send(&deck, sample(.moved, on("f", dx: 12), at: 0.05, finger: 1)).isEmpty)
        #expect(send(&deck, sample(.moved, on("j", dx: 12), at: 0.1, finger: 2)).isEmpty)
        #expect(deck.growth == 0)
    }

    @Test func aFingerLiftingAsTheTrackpadGrowsIsTypedNotClicked() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("g"), at: 0, finger: 1))
        _ = send(&deck, sample(.began, on("k"), at: 0.02, finger: 2))
        let effects = send(&deck,
            sample(.moved, on("g", dx: 60), at: 0.1, finger: 1),
            sample(.ended, on("k"), at: 0.1, finger: 2))
        #expect(keys(effects) == ["down k", "up k"])
        #expect(trackpad(effects).map(\.id) == [1], "only the finger still down joins the trackpad")
    }

    @Test func keysTakeNoTouchesWhileTheyCannotBeUsed() {
        var deck = recognizer()
        deck.acceptsKeys = false
        let keyClaimed = deck.claims(on("a"))
        #expect(!keyClaimed)
        let bandClaimed = deck.claims(ViewPoint(x: 100, y: layout.trackpadRegions[1].midY))
        #expect(bandClaimed, "the trackpad beside them still works")
    }

    // MARK: The trackpad beside the keys

    @Test func aFingerFromBesideTheKeysGrowsTheTrackpadAsItNearsThemAndKeepsItOnceThere() {
        var deck = recognizer()
        let band = layout.trackpadRegions[1]
        var point = ViewPoint(x: band.midX, y: band.maxY - 6)
        #expect(trackpad(send(&deck, sample(.began, point, at: 0))).count == 1)
        point.y = layout.keys.maxY + DeckTouchRecognizer.approachDistance / 2
        _ = send(&deck, sample(.moved, point, at: 0.05))
        #expect(deck.growth == 0.5)
        point.y = layout.keys.maxY - 1
        _ = send(&deck, sample(.moved, point, at: 0.1))
        #expect(deck.growth == 1)
        let joined = send(&deck, sample(.began, on("q"), at: 0.15, finger: 2))
        #expect(trackpad(joined).map(\.phase) == [.began], "a finger landing where the keys were joins")
        _ = send(&deck, sample(.ended, point, at: 0.2), sample(.ended, on("q"), at: 0.2, finger: 2))
        #expect(deck.growth == 0)
    }

    @Test func aFingerRestingOnAKeyJoinsWhenTheTrackpadGrowsFromBesideIt() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("j"), at: 0, finger: 1))
        let band = layout.trackpadRegions[1]
        _ = send(&deck, sample(.began, ViewPoint(x: 100, y: band.maxY - 4), at: 0.01, finger: 2))
        let reached = send(&deck, sample(.moved, ViewPoint(x: 100, y: layout.keys.maxY - 1), at: 0.1, finger: 2))
        #expect(deck.growth == 1)
        #expect(trackpad(reached).contains { $0.id == 1 && $0.phase == .began })
        #expect(deck.advance(to: 0.5).isEmpty, "its key is not held")
        #expect(keys(send(&deck, sample(.ended, on("j"), at: 0.6, finger: 1))).isEmpty)
    }

    /// UIKit asks the deck's view whether it claims a touch before it delivers it: the last finger
    /// of a grown trackpad can lift in between.
    @Test func aFingerClaimedWhileTheTrackpadHadGrownIsItsEvenIfItShrankSince() {
        var deck = recognizer()
        _ = send(&deck, sample(.began, on("g"), at: 0, finger: 1))
        _ = send(&deck, sample(.moved, on("g", dx: 60), at: 0.1, finger: 1))
        let claimed = deck.claims(on("q"))
        #expect(claimed)
        _ = send(&deck, sample(.ended, on("g", dx: 60), at: 0.2, finger: 1))
        let landed = send(&deck, sample(.began, on("q"), at: 0.2, finger: 2))
        #expect(trackpad(landed).map(\.phase) == [.began])
        #expect(keys(send(&deck, sample(.ended, on("q"), at: 0.25, finger: 2))).isEmpty)
    }

    @Test func aTapBesideTheKeysIsTheTrackpadsAndDoesNotGrowIt() {
        var deck = recognizer()
        let point = ViewPoint(x: 100, y: layout.trackpadRegions[1].midY)
        #expect(trackpad(send(&deck, sample(.began, point, at: 0))).count == 1)
        #expect(trackpad(send(&deck, sample(.ended, point, at: 0.05))).count == 1)
        #expect(deck.growth == 0)
    }

    @Test func aFingerThatLiftsTakesItsApproachWithIt() {
        var deck = recognizer()
        let band = layout.trackpadRegions[1]
        _ = send(&deck, sample(.began, ViewPoint(x: 100, y: band.maxY - 4), at: 0, finger: 1))
        _ = send(&deck, sample(.began, ViewPoint(x: 300, y: band.maxY - 4), at: 0, finger: 2))
        let near = ViewPoint(x: 300, y: layout.keys.maxY + DeckTouchRecognizer.approachDistance / 2)
        _ = send(&deck, sample(.moved, near, at: 0.05, finger: 2))
        #expect(deck.growth == 0.5)
        _ = send(&deck, sample(.ended, near, at: 0.1, finger: 2))
        #expect(deck.growth == 0)
    }

    @Test func theTrackpadAloneIsAllTrackpad() {
        var deck = recognizer(showsKeys: false)
        let claimed = deck.claims(on("a"))
        #expect(claimed)
        #expect(trackpad(send(&deck, sample(.began, on("a"), at: 0))).count == 1)
        #expect(trackpad(send(&deck, sample(.ended, on("a"), at: 0.4))).count == 1)
        #expect(deck.advance(to: 1).isEmpty)
    }
}

@MainActor
@Suite struct DeckTrackpadSessionTests {
    /// The deck as on an iPhone Duo folded like a laptop, with the Mac keyboard up.
    private func keyboardUp(_ fixture: Fixture) async throws -> (SessionModel, DeckLayout) {
        let model = try await fixture.connectedModel()
        model.setInputPanel(.deckKeyboard)
        let layout = DeckLayout(in: ViewSize(width: 657, height: 420))
        model.setDeckLayout(layout, showsKeys: true)
        return (model, layout)
    }

    private func touch(_ model: SessionModel, _ phase: TouchSample.Phase, _ point: ViewPoint, _ time: inout Double, finger id: Int = 1) {
        time += 0.01
        model.handleTouches([TouchSample(id: id, phase: phase, location: point, timestamp: time)], on: .deck)
    }

    @Test func theFingerThatGrowsTheTrackpadGoesOnMovingThePointerInEvenSteps() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let band = layout.trackpadRegions[1]
        var time = 1.0
        var point = ViewPoint(x: band.midX, y: band.maxY - 4)
        touch(model, .began, point, &time)
        var positions: [Double] = []
        var reachedKeys: Int?
        // Straight up, out of the band and on across the keys.
        for step in 0..<60 {
            point.y -= 2
            touch(model, .moved, point, &time)
            positions.append(model.uiState.pointer.y)
            if reachedKeys == nil, point.y <= layout.keys.maxY { reachedKeys = step }
        }
        let crossing = try #require(reachedKeys)
        #expect(crossing > 12 && crossing < 48)
        #expect(model.uiState.deckTrackpadGrowth == 1)
        #expect(try #require(positions.last) > 0, "the pointer has not run into the top of the display")
        let steps = zip(positions, positions.dropFirst()).map { $1 - $0 }[(crossing - 6)...(crossing + 6)]
        let first = try #require(steps.first)
        #expect(first < 0)
        #expect(steps.allSatisfy { abs($0 - first) < 0.001 }, "no jump and no pause where the keys begin")
        touch(model, .ended, point, &time)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        #expect(fixture.backend.sessions[0].receivedInput.compactMap(\.key).isEmpty)
        model.disconnect()
    }

    @Test func aSecondFingerOverTheKeysTurnsTheStrokeIntoAScroll() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let session = fixture.backend.sessions[0]
        let band = layout.trackpadRegions[0]
        var time = 1.0
        var first = ViewPoint(x: 200, y: band.midY)
        touch(model, .began, first, &time)
        for _ in 0..<20 {
            first.y += 5
            touch(model, .moved, first, &time)
        }
        #expect(model.uiState.deckTrackpadGrowth == 1)
        var second = ViewPoint(x: 300, y: layout.keys.midY)
        #expect(model.deckTrackpadClaims(second))
        touch(model, .began, second, &time, finger: 2)
        for _ in 0..<20 {
            first.y += 4
            second.y += 4
            time += 0.01
            model.handleTouches([
                TouchSample(id: 1, phase: .moved, location: first, timestamp: time),
                TouchSample(id: 2, phase: .moved, location: second, timestamp: time),
            ], on: .deck)
        }
        #expect(session.receivedInput.contains { if case .scroll = $0 { true } else { false } })
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        touch(model, .ended, first, &time, finger: 1)
        touch(model, .ended, second, &time, finger: 2)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        // With every finger up, a touch on the keys types again.
        touch(model, .began, second, &time, finger: 3)
        touch(model, .ended, second, &time, finger: 3)
        try await waitUntil { !session.receivedInput.compactMap(\.key).isEmpty }
        model.disconnect()
    }

    @Test func aTapOnAKeyTypesItAndMovesNothing() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let session = fixture.backend.sessions[0]
        let a = try #require(layout.keyFrames.first { $0.key.id == "a" }).frame.center
        let before = model.uiState.pointer
        var time = 1.0
        touch(model, .began, a, &time)
        #expect(session.receivedInput.compactMap(\.key).isEmpty, "nothing is sent while the finger is down")
        touch(model, .ended, a, &time)
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 2 }
        let keys = session.receivedInput.compactMap(\.key)
        #expect(keys.map(\.key) == [.a, .a] && keys.map(\.phase) == [.down, .up])
        #expect(model.uiState.pointer == before)
        model.disconnect()
    }

    @Test func aSlideThatStartsOnTheKeysMovesThePointerAndTypesNothing() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let session = fixture.backend.sessions[0]
        var point = try #require(layout.keyFrames.first { $0.key.id == "d" }).frame.center
        let before = model.uiState.pointer
        var time = 1.0
        touch(model, .began, point, &time)
        for _ in 0..<12 {
            point.x += 8
            touch(model, .moved, point, &time)
        }
        #expect(model.uiState.deckTrackpadGrowth == 1)
        touch(model, .ended, point, &time)
        #expect(model.uiState.pointer.x > before.x)
        #expect(session.receivedInput.compactMap(\.key).isEmpty)
        model.disconnect()
    }

    @Test func choosingAPanelDockingAndThePasswordFieldShrinkTheTrackpadBack() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        let band = layout.trackpadRegions[1]
        var time = 1.0
        func grow() {
            var point = ViewPoint(x: band.midX, y: band.midY)
            touch(model, .began, point, &time)
            for _ in 0..<10 {
                point.y -= 6
                touch(model, .moved, point, &time)
            }
        }
        grow()
        #expect(model.uiState.deckTrackpadGrowth == 1)
        model.setDeckDocked(true)
        #expect(model.uiState.deckTrackpadGrowth == 0)

        grow()
        #expect(model.uiState.deckTrackpadGrowth == 1)
        model.setPasswordEntryPresented(true)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        model.setPasswordEntryPresented(false)

        grow()
        #expect(model.uiState.deckTrackpadGrowth == 1)
        model.setInputPanel(.trackpad)
        #expect(model.uiState.deckTrackpadGrowth == 0)
        model.setDeckLayout(layout, showsKeys: false)
        #expect(model.deckTrackpadClaims(layout.keys.center), "the deck shows the trackpad alone")
        model.disconnect()
    }
}
