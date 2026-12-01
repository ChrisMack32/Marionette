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

@Suite struct DeckTrackpadTrackerTests {
    /// A band 40 points tall under keys that end at y = 300.
    private func tracker() -> DeckTrackpadTracker {
        var tracker = DeckTrackpadTracker()
        tracker.showsKeys = true
        tracker.keys = ViewRect(x: 4, y: 4, width: 600, height: 296)
        tracker.regions = [ViewRect(x: 0, y: 304, width: 608, height: 40)]
        return tracker
    }

    private func sample(_ phase: TouchSample.Phase, _ x: Double, _ y: Double, finger id: Int = 1) -> TouchSample {
        TouchSample(id: id, phase: phase, location: ViewPoint(x: x, y: y), timestamp: 0)
    }

    private func admit(_ tracker: inout DeckTrackpadTracker, _ samples: TouchSample..., hitTested: Bool = false) -> [TouchSample] {
        tracker.admit(samples, tapSlop: 10, hitTested: hitTested)
    }

    @Test func aTouchThatBeginsOnTheKeysIsNotTheTrackpads() {
        var tracker = tracker()
        #expect(!tracker.claims(ViewPoint(x: 100, y: 100)))
        #expect(tracker.claims(ViewPoint(x: 100, y: 320)))
        #expect(admit(&tracker, sample(.began, 100, 100)).isEmpty)
        #expect(admit(&tracker, sample(.moved, 100, 120)).isEmpty)
        #expect(admit(&tracker, sample(.ended, 100, 120)).isEmpty)
        #expect(!tracker.isTracking)
    }

    @Test func aFingerNearingTheKeysGrowsTheTrackpadAndReachingThemKeepsItGrown() {
        var tracker = tracker()
        #expect(admit(&tracker, sample(.began, 100, 330)).count == 1)
        #expect(admit(&tracker, sample(.moved, 130, 330)).count == 1)
        #expect(tracker.growth == 0, "along the band, well clear of the keys")
        _ = admit(&tracker, sample(.moved, 140, 306))
        #expect(tracker.growth == 0.5, "half way through the approach")
        _ = admit(&tracker, sample(.moved, 140, 330))
        #expect(tracker.growth == 0, "and back again before reaching them")
        _ = admit(&tracker, sample(.moved, 150, 300))
        #expect(tracker.growth == 1)
        #expect(tracker.claims(ViewPoint(x: 300, y: 50)), "the whole deck is the trackpad now")
        _ = admit(&tracker, sample(.moved, 150, 335))
        #expect(tracker.growth == 1, "it stays grown wherever the finger goes")
        #expect(admit(&tracker, sample(.moved, 200, 100)).count == 1)
    }

    @Test func aTapBesideTheKeysDoesNotGrowIt() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 306))
        _ = admit(&tracker, sample(.moved, 103, 305))
        #expect(tracker.growth == 0)
        #expect(admit(&tracker, sample(.ended, 103, 305)).count == 1)
        #expect(!tracker.claims(ViewPoint(x: 300, y: 50)))
    }

    @Test func onceGrownAFingerAnywhereJoinsUntilTheLastOneLifts() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 330))
        _ = admit(&tracker, sample(.moved, 100, 250))
        #expect(admit(&tracker, sample(.began, 400, 60, finger: 2)).count == 1, "where a key was")
        #expect(admit(&tracker, sample(.moved, 100, 240, finger: 1), sample(.moved, 400, 50, finger: 2)).count == 2)
        _ = admit(&tracker, sample(.ended, 100, 240, finger: 1))
        #expect(tracker.growth == 1, "one finger is still down")
        _ = admit(&tracker, sample(.ended, 400, 50, finger: 2))
        #expect(tracker.growth == 0)
        #expect(!tracker.claims(ViewPoint(x: 400, y: 60)))
    }

    @Test func cancelledTouchesShrinkItBack() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 330))
        _ = admit(&tracker, sample(.moved, 100, 250))
        #expect(admit(&tracker, sample(.cancelled, 100, 250)).count == 1)
        #expect(tracker.growth == 0 && !tracker.isTracking)
    }

    @Test func afterAResetWhatTheFingersGoOnToDoIsDropped() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 330))
        _ = admit(&tracker, sample(.moved, 100, 250))
        tracker.reset()
        #expect(tracker.growth == 0)
        #expect(admit(&tracker, sample(.moved, 100, 240)).isEmpty)
        #expect(admit(&tracker, sample(.ended, 100, 240)).isEmpty)
    }

    @Test func aFingerLeavingTheBandAwayFromTheKeysJustKeepsTracking() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 330))
        #expect(admit(&tracker, sample(.moved, 100, 400)).count == 1, "past the bottom of the deck")
        #expect(tracker.growth == 0)
    }

    @Test func withNoRoomBesideTheKeysNothingIsTheTrackpadsUntilTheDeckShowsItAlone() {
        var tracker = tracker()
        tracker.regions = []
        #expect(!tracker.claims(ViewPoint(x: 100, y: 320)))
        #expect(admit(&tracker, sample(.began, 100, 320)).isEmpty)
        tracker.showsKeys = false
        #expect(tracker.claims(ViewPoint(x: 100, y: 100)))
        #expect(admit(&tracker, sample(.began, 100, 100)).count == 1)
        _ = admit(&tracker, sample(.moved, 100, 200))
        #expect(tracker.growth == 0, "the trackpad alone has nothing to grow over")
    }

    @Test func aFingerThatLiftsTakesItsApproachWithIt() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 330, finger: 1))
        _ = admit(&tracker, sample(.began, 300, 330, finger: 2))
        _ = admit(&tracker, sample(.moved, 320, 330, finger: 2))
        _ = admit(&tracker, sample(.moved, 320, 306, finger: 2))
        #expect(tracker.growth == 0.5)
        _ = admit(&tracker, sample(.ended, 320, 306, finger: 2))
        #expect(tracker.growth == 0, "the finger still down is well clear of the keys")
        #expect(!tracker.claims(ViewPoint(x: 300, y: 50)))
    }

    /// UIKit asks the deck's view whether it claims a touch before it delivers it: the last finger
    /// of a grown trackpad can lift in between.
    @Test func aFingerTheDeckClaimedWhereItLandedIsTheTrackpadsEvenIfTheClaimHasLapsed() {
        var tracker = tracker()
        _ = admit(&tracker, sample(.began, 100, 330, finger: 1), hitTested: true)
        _ = admit(&tracker, sample(.moved, 100, 250, finger: 1), hitTested: true)
        #expect(tracker.claims(ViewPoint(x: 300, y: 50)))
        _ = admit(&tracker, sample(.ended, 100, 250, finger: 1), hitTested: true)
        #expect(!tracker.claims(ViewPoint(x: 300, y: 50)))
        #expect(admit(&tracker, sample(.began, 300, 50, finger: 2), hitTested: true).count == 1)
        #expect(admit(&tracker, sample(.ended, 300, 50, finger: 2), hitTested: true).count == 1)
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
        #expect(!model.deckTrackpadClaims(second), "the keys are keys again")
        model.disconnect()
    }

    @Test func aTouchOnTheKeysDoesNotMoveThePointer() async throws {
        let fixture = try Fixture()
        let (model, layout) = try await keyboardUp(fixture)
        var time = 1.0
        let before = model.uiState.pointer
        var point = layout.keys.center
        touch(model, .began, point, &time)
        for _ in 0..<10 {
            point.x += 8
            touch(model, .moved, point, &time)
        }
        touch(model, .ended, point, &time)
        #expect(model.uiState.pointer == before)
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
