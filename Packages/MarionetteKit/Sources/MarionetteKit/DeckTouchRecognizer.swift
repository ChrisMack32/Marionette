// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopInteraction

/// Decides, for every finger on the input deck while the Mac keyboard is up, whether it is typing
/// or using the trackpad, and when the trackpad has grown over the keys.
///
/// A finger that starts beside the keys (``DeckLayout/trackpadRegions``) is the trackpad's. A finger
/// that starts on a key sends nothing until its intent is plain, as the system keyboard sends a
/// letter only when it lifts:
///
/// - Lifted before anything else happened, it was a tap: the key goes down and up.
/// - Held still for ``holdDelay``, it is holding the key, which goes down then and stays down until
///   it lifts. It is a key from then on, whatever it does.
/// - Slid further than a key is wide within ``holdDelay``, or moving at the same time as another
///   finger on the keys, it was never typing: typing does not slide, and fingers that type do not
///   move together. The trackpad grows over the keys and takes it, and every finger that lands until
///   the last one lifts. A key already held stays held, so holding Space while dragging works.
/// - Moved, but neither of those: it is not holding the key, and a tap does not last that long. It
///   becomes the trackpad's once it has slid ``minimumSlide``; lifted before then, it sends nothing.
///
/// Keys go down in the order they were touched: a key is sent only after every key touched before
/// it, which keeps fast, overlapping typing in order and a held modifier ahead of its letter. A
/// modifier latches when tapped, so it is never held and never counted as moving with another
/// finger.
///
/// Points are in the coordinates of the deck's surface, as ``DeckLayout`` gives them; times are the
/// touches' timestamps.
struct DeckTouchRecognizer: Sendable, Hashable {
    /// The parts of the surface that are trackpad while the keys are up.
    var regions: [ViewRect] = []
    /// Where the keys are, gaps between them included.
    var keys = ViewRect.zero
    var keyFrames: [DeckLayout.KeyFrame] = []
    /// The width of a key one unit wide, in points.
    var keyUnit = 0.0
    /// The deck shows the Mac keyboard. Otherwise it shows the trackpad alone, and all of it is
    /// trackpad; so it is until the deck has said otherwise.
    var showsKeys = false
    /// The keys can be used. While they cannot, touches on them are left to the keys, which are
    /// drawn disabled.
    var acceptsKeys = true
    /// How far the trackpad has grown over the keys, from 0 (not at all) to 1 (it has them).
    private(set) var growth = 0.0
    /// The keys under a finger, to be drawn pressed: held, or waiting to see what the finger does.
    private(set) var pressedKeys: Set<String> = []

    enum Effect: Sendable, Hashable {
        /// Touches for the trackpad's interpreter.
        case trackpad([TouchSample])
        case keyDown(MacKeyboardLayout.Key)
        case keyUp(MacKeyboardLayout.Key)
        /// A modifier key was tapped, which latches it.
        case modifierTapped(MacKeyboardLayout.Key)
    }

    private enum Role: Sendable, Hashable {
        case trackpad
        /// On a key, or between keys (`nil`), and not yet known to be typing.
        case pending(MacKeyboardLayout.Key?)
        case held(MacKeyboardLayout.Key)
        /// A modifier whose tap was sent because a key touched after it was.
        case tappedModifier(MacKeyboardLayout.Key)
    }

    private struct Finger: Sendable, Hashable {
        var role: Role
        var start: ViewPoint
        var last: ViewPoint
        var startTime: Double
        /// When it was put down, among the fingers that are down: keys go down in this order.
        var order: Int
        /// Has gone further than a tap may.
        var hasTravelled = false

        var isPendingModifier: Bool {
            if case .pending(let key?) = role { DeckTouchRecognizer.isModifier(key) } else { false }
        }
    }

    private var fingers: [Int: Finger] = [:]
    private var nextOrder = 0
    private var hasGrown = false
    /// The trackpad had grown when the deck's view last claimed a touch. UIKit asks before it
    /// delivers, and the last finger of a grown trackpad can lift in between: the touch it claimed
    /// is still the trackpad's.
    private var claimedWhileGrown = false

    /// How long a finger stays still on a key before the key is held, in seconds: longer than a
    /// typing tap lasts. The key then starts repeating ``KeyboardState/repeatDelay`` later.
    static let holdDelay = 0.3
    /// The least distance, in points, a finger slides from a key to be using the trackpad: about a
    /// key's width within ``holdDelay``, this much at any time after.
    static let minimumSlide = 28.0
    /// The distance from the keys at which they begin to give way to a finger approaching them
    /// from beside them, in points.
    static let approachDistance = 12.0

    var isTracking: Bool { !fingers.isEmpty }

    /// When ``advance(to:)`` has a key to hold, if a finger stays where it is.
    var nextDeadline: Double? {
        fingers.values.compactMap { finger -> Double? in
            guard case .pending(let key?) = finger.role, !Self.isModifier(key), !finger.hasTravelled else { return nil }
            return finger.startTime + Self.holdDelay
        }.min()
    }

    /// Whether a finger landing at `point` is the deck's to read: the trackpad's, or a key's, which
    /// it reads too so that a stroke begun on the keys can become the trackpad's.
    mutating func claims(_ point: ViewPoint) -> Bool {
        claimedWhileGrown = hasGrown
        return isTrackpad(point) || (acceptsKeys && keys.contains(point))
    }

    /// Takes one event's touches and returns what they come to.
    /// - Parameters:
    ///   - tapSlop: how far a finger may travel and still be a tap, in points.
    ///   - hitTested: the touches came to the deck's view because it claimed each one where it
    ///     landed. Such a finger is the deck's even if the claim has lapsed since.
    mutating func admit(_ samples: [TouchSample], tapSlop: Double, hitTested: Bool) -> [Effect] {
        var effects: [Effect] = []
        var trackpad: [TouchSample] = []
        var moved: Set<Int> = []
        var slid = false
        for sample in samples {
            switch sample.phase {
            case .began:
                let trackpadFinger = isTrackpad(sample.location) || (hitTested && claimedWhileGrown)
                guard trackpadFinger || (acceptsKeys && keys.contains(sample.location)) || hitTested else { continue }
                let role: Role = trackpadFinger ? .trackpad : .pending(acceptsKeys ? key(at: sample.location) : nil)
                fingers[sample.id] = Finger(role: role, start: sample.location, last: sample.location, startTime: sample.timestamp, order: nextOrder)
                nextOrder += 1
                if role == .trackpad { trackpad.append(sample) }
            case .moved:
                guard var finger = fingers[sample.id] else { continue }
                finger.last = sample.location
                if sample.location.distance(to: finger.start) > tapSlop { finger.hasTravelled = true }
                fingers[sample.id] = finger
                moved.insert(sample.id)
                switch finger.role {
                case .trackpad:
                    trackpad.append(sample)
                case .pending:
                    let distance = sample.location.distance(to: finger.start)
                    let quick = sample.timestamp - finger.startTime < Self.holdDelay
                    if distance > (quick ? max(Self.minimumSlide, keyUnit) : Self.minimumSlide) { slid = true }
                default:
                    break
                }
            case .ended, .cancelled:
                guard let finger = fingers.removeValue(forKey: sample.id) else { continue }
                switch finger.role {
                case .trackpad:
                    trackpad.append(sample)
                case .pending(let key?) where sample.phase == .ended:
                    if Self.isModifier(key) {
                        effects += sendKeys(touchedBefore: finger.order)
                        effects.append(.modifierTapped(key))
                    } else if !finger.hasTravelled || sample.timestamp - finger.startTime < Self.holdDelay {
                        effects += sendKeys(touchedBefore: finger.order)
                        effects += [.keyDown(key), .keyUp(key)]
                    }
                case .held(let key):
                    effects.append(.keyUp(key))
                case .pending, .tappedModifier:
                    break
                }
            }
        }
        // Two fingers moving on the keys at once are not typing.
        let movingTogether = fingers.filter { id, finger in
            guard case .pending = finger.role, !finger.isPendingModifier else { return false }
            return finger.hasTravelled && moved.contains(id)
        }
        let time = samples.map(\.timestamp).max() ?? 0
        if slid || movingTogether.count >= 2 || approachReachesKeys() {
            grow(at: time, into: &trackpad)
        }
        if fingers.isEmpty {
            hasGrown = false
            nextOrder = 0
        }
        updateAppearance()
        if !trackpad.isEmpty { effects.append(.trackpad(trackpad)) }
        return effects
    }

    /// Holds the keys whose fingers have stayed put for ``holdDelay`` by `time`.
    mutating func advance(to time: Double) -> [Effect] {
        let due = fingers.values.filter { finger in
            guard case .pending(let key?) = finger.role else { return false }
            return !Self.isModifier(key) && !finger.hasTravelled && finger.startTime + Self.holdDelay <= time
        }
        guard let latest = due.map(\.order).max() else { return [] }
        let effects = sendKeys(touchedBefore: latest + 1)
        updateAppearance()
        return effects
    }

    /// Forgets the fingers that are down: their gesture was abandoned, and what they do next is not
    /// the deck's. Returns the key-ups for the keys they held.
    mutating func reset() -> [Effect] {
        let held = fingers.values.sorted { $0.order < $1.order }.compactMap { finger -> Effect? in
            if case .held(let key) = finger.role { .keyUp(key) } else { nil }
        }
        fingers = [:]
        hasGrown = false
        nextOrder = 0
        updateAppearance()
        return held
    }

    // MARK: Deciding

    private func isTrackpad(_ point: ViewPoint) -> Bool {
        !showsKeys || hasGrown || regions.contains { $0.contains(point) }
    }

    private func key(at point: ViewPoint) -> MacKeyboardLayout.Key? {
        keyFrames.first { $0.frame.contains(point) }?.key
    }

    fileprivate static func isModifier(_ key: MacKeyboardLayout.Key) -> Bool {
        if case .modifier = key.role { true } else { false }
    }

    /// A finger that started beside the keys has travelled into them.
    private func approachReachesKeys() -> Bool {
        guard showsKeys, !hasGrown, !regions.isEmpty else { return false }
        return fingers.values.contains { $0.role == .trackpad && $0.hasTravelled && distance(from: $0.last, to: keys) <= 0 }
    }

    /// Sends every key whose finger went down before `order` and is still waiting: as a hold, or a
    /// modifier's tap. A finger that has moved is not holding its key, and sends nothing.
    private mutating func sendKeys(touchedBefore order: Int) -> [Effect] {
        var effects: [Effect] = []
        for (id, finger) in fingers.sorted(by: { $0.value.order < $1.value.order }) where finger.order < order {
            guard case .pending(let key?) = finger.role else { continue }
            if Self.isModifier(key) {
                fingers[id]?.role = .tappedModifier(key)
                effects.append(.modifierTapped(key))
            } else if !finger.hasTravelled {
                fingers[id]?.role = .held(key)
                effects.append(.keyDown(key))
            }
        }
        return effects
    }

    /// The trackpad takes the whole deck. Fingers waiting on keys become its fingers from where
    /// they are now, so the pointer starts from there without a jump.
    private mutating func grow(at time: Double, into trackpad: inout [TouchSample]) {
        hasGrown = true
        for (id, finger) in fingers.sorted(by: { $0.key < $1.key }) {
            guard case .pending = finger.role else { continue }
            fingers[id]?.role = .trackpad
            trackpad.append(TouchSample(id: id, phase: .began, location: finger.last, timestamp: time))
        }
    }

    private mutating func updateAppearance() {
        pressedKeys = Set(fingers.values.compactMap { finger -> String? in
            switch finger.role {
            case .pending(let key?), .held(let key), .tappedModifier(let key): key.id
            default: nil
            }
        })
        if hasGrown {
            growth = 1
            return
        }
        let nearest = fingers.values
            .filter { $0.role == .trackpad && $0.hasTravelled }
            .map { distance(from: $0.last, to: keys) }
            .min()
        guard showsKeys, !regions.isEmpty, let nearest else {
            growth = 0
            return
        }
        growth = max(0, 1 - nearest / Self.approachDistance)
    }

    private func distance(from point: ViewPoint, to rect: ViewRect) -> Double {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
