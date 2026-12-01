// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MarionetteKit

/// A Mac-layout keyboard for the input deck. Sends key codes, not text. The deck reads the touches
/// on it (``SessionModel/handleTouches(_:on:hitTested:)``): a key goes down when its finger lifts or
/// has held it, and is drawn pressed while a finger is on it. Modifiers latch as on the bar above the
/// system keyboard; both share the session model's modifier state. VoiceOver presses a key with its
/// own action.
struct MacKeyboardView: View {
    let session: SessionModel
    /// The deck's layout: the keys are drawn where it reads them.
    let layout: DeckLayout

    var body: some View {
        let pressed = session.uiState.deckPressedKeys
        ZStack(alignment: .topLeading) {
            ForEach(layout.keyFrames, id: \.key.id) { placed in
                keyCap(placed.key, pressed: pressed.contains(placed.key.id))
                    .frame(width: placed.frame.width, height: placed.frame.height)
                    .offset(x: placed.frame.x - layout.keys.x, y: placed.frame.y - layout.keys.y)
            }
        }
        .frame(width: layout.keys.width, height: layout.keys.height, alignment: .topLeading)
        // Key width is bounded by the screen, so legends stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(!session.acceptsInput)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-keyboard")
    }

    @ViewBuilder
    private func keyCap(_ key: MacKeyboardLayout.Key, pressed: Bool) -> some View {
        if case .modifier(let modifier) = key.role {
            ModifierKeyCap(session: session, modifier: modifier, side: key.modifierSide, label: key.label, pressed: pressed)
                .accessibilityLabel(key.accessibilityName)
        } else {
            let shifted = session.uiState.modifiers.isActive(.shift)
            let legend = shifted ? (key.shiftedLabel ?? key.label) : key.label
            KeyCap(
                tone: key.role == .character ? .character : .control,
                accessibilityName: key.accessibilityName,
                pressed: pressed,
                onPress: { session.keyDown(key.key) },
                onRelease: { session.keyUp(key.key) }
            ) {
                Text(legend)
                    .font(.system(key.role == .character ? .title3 : .footnote, design: .rounded))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
            }
            .accessibilityIdentifier("mac-key-\(key.id)")
        }
    }
}
