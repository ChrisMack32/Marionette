// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopInteraction

/// Decides which touches on the input deck are the trackpad's while the Mac keyboard is up, and when
/// the trackpad has grown over the keys.
///
/// The trackpad is then only the parts of the deck's surface beside the keys
/// (``DeckLayout/trackpadRegions``). A finger that starts there and travels to the keys makes the
/// whole surface the trackpad: the same finger goes on moving the pointer, and fingers that land
/// where the keys were join its gesture. That lasts until every finger has lifted.
///
/// Points are in the coordinates of the deck's surface, as ``DeckLayout`` gives them.
struct DeckTrackpadTracker: Sendable, Hashable {
    /// The parts of the surface that are trackpad while the keys are up.
    var regions: [ViewRect] = []
    /// Where the keys are.
    var keys = ViewRect.zero
    /// The deck shows the Mac keyboard. Otherwise it shows the trackpad alone, and all of it is
    /// trackpad; so it is until the deck has said otherwise.
    var showsKeys = false
    /// How far the trackpad has grown over the keys, from 0 (not at all) to 1 (it has them). It
    /// follows the finger nearest the keys and stays at 1 once one has reached them.
    private(set) var growth = 0.0

    private struct Finger: Sendable, Hashable {
        var start: ViewPoint
        var last: ViewPoint
        /// Has gone further than a tap may: a tap beside the keys is a click, not a way in.
        var hasTravelled = false
    }

    private var fingers: [Int: Finger] = [:]
    private var hasGrown = false

    /// The distance from the keys at which they begin to give way to an approaching finger, in points.
    static let approachDistance = 12.0

    var isTracking: Bool { !fingers.isEmpty }

    /// Whether a finger landing at `point` would be the trackpad's.
    func claims(_ point: ViewPoint) -> Bool {
        !showsKeys || hasGrown || regions.contains { $0.contains(point) }
    }

    /// Takes one event's touches and returns those that are the trackpad's, for its interpreter.
    /// - Parameters:
    ///   - tapSlop: how far a finger may travel and still be a tap.
    ///   - hitTested: the touches came to the deck's view because it claimed each one where it
    ///     landed. Such a finger is the trackpad's even if the claim has lapsed since: UIKit asks
    ///     before it delivers, and the last finger of a grown trackpad can lift in between.
    mutating func admit(_ samples: [TouchSample], tapSlop: Double, hitTested: Bool) -> [TouchSample] {
        var admitted: [TouchSample] = []
        for sample in samples {
            switch sample.phase {
            case .began:
                guard hitTested || claims(sample.location) else { continue }
                fingers[sample.id] = Finger(start: sample.location, last: sample.location)
            case .moved:
                guard var finger = fingers[sample.id] else { continue }
                finger.last = sample.location
                if sample.location.distance(to: finger.start) > tapSlop { finger.hasTravelled = true }
                fingers[sample.id] = finger
            case .ended, .cancelled:
                guard fingers.removeValue(forKey: sample.id) != nil else { continue }
            }
            admitted.append(sample)
        }
        updateGrowth()
        return admitted
    }

    /// Forgets the fingers that are down: their gesture was abandoned, and what they do next is not
    /// the trackpad's.
    mutating func reset() {
        fingers = [:]
        hasGrown = false
        growth = 0
    }

    private mutating func updateGrowth() {
        if fingers.isEmpty { hasGrown = false }
        guard !hasGrown else {
            growth = 1
            return
        }
        let nearest = fingers.values.filter(\.hasTravelled).map { distance(from: $0.last, to: keys) }.min()
        guard showsKeys, !regions.isEmpty, let nearest else {
            growth = 0
            return
        }
        hasGrown = nearest <= 0
        growth = hasGrown ? 1 : max(0, 1 - nearest / Self.approachDistance)
    }

    private func distance(from point: ViewPoint, to rect: ViewRect) -> Double {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
