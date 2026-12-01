// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MarionetteKit

/// The lower pane of a session: a trackpad, with or without the Mac keyboard on it.
///
/// Folded like a laptop, the deck always fills the pane below the fold. Otherwise it is a panel over
/// the bottom of the remote display, shown when the keyboard control chose the trackpad or the Mac
/// keyboard. The deck stays in the view tree; only what it draws changes.
struct InputDeck: View {
    let session: SessionModel
    @Environment(\.foldContext) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The deck takes no touches for a moment after it appears or goes between the keys and the
    /// trackpad. A second quick tap on the control that did it (the keyboard control, which moves up
    /// to make room, or the trackpad's button) would otherwise land on the trackpad or a key that
    /// has just arrived under the finger, and reach the Mac.
    @State private var isSettled = true

    private var isDocked: Bool { fold.pose == .docked }

    var body: some View {
        let surface = isDocked ? session.uiState.deckSurface : session.shownDeckSurface
        GeometryReader { proxy in
            Group {
                if isDocked {
                    DeckPanel(session: session, surface: surface ?? .keyboard)
                } else if let surface {
                    // Room for five rows of keys and the function row. The trackpad alone is the
                    // same height, so going between the two leaves the remote picture where it is.
                    let height = min(380, max(270, proxy.size.height * 0.48))
                    DeckPanel(session: session, surface: surface)
                        .frame(height: height)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .onChange(of: height + proxy.safeAreaInsets.bottom, initial: true) { _, overlap in
                            session.setDeckOverlap(overlap)
                        }
                        .transition(.move(edge: .bottom))
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: surface != nil)
            // Out of the way only while the session is not live, the deck keeps its room, so that the
            // picture does not move there and back around a reconnection.
            .onChange(of: isDocked || session.uiState.deckSurface == nil, initial: true) { _, clear in
                if clear { session.setDeckOverlap(0) }
            }
        }
        // With nothing to draw, the deck must not take touches meant for the remote display.
        .allowsHitTesting((isDocked || surface != nil) && isSettled)
        .task(id: surface) {
            guard isDocked || surface != nil else {
                isSettled = true
                return
            }
            isSettled = false
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { isSettled = true }
        }
    }
}

/// What the deck draws: the trackpad alone, or the Mac keyboard with a trackpad in whatever room
/// the keys leave beside them. A finger that goes from there into the keys has the whole deck as a
/// trackpad until it lifts: the keys give way to it as the finger nears them, as the system
/// keyboard's do when its space bar is held.
private struct DeckPanel: View {
    let session: SessionModel
    let surface: DeckSurface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            let layout = DeckLayout(in: whole.size)
            let growth = session.uiState.deckTrackpadGrowth
            let showsKeys = surface == .keyboard
            let trackpad = showsKeys ? layout.trackpadRegions : [whole]
            ZStack(alignment: .topLeading) {
                if showsKeys {
                    ForEach(layout.trackpadRegions, id: \.self) { region in
                        TrackpadSurface().placed(at: region)
                    }
                    // Faded out, the keys stay: one that is held when the trackpad grows over it is
                    // let go by its own finger. They cannot be touched there, under the trackpad.
                    MacKeyboardView(session: session, layout: layout.keyboard)
                        .placed(at: layout.keys)
                        .opacity(1 - growth)
                        .accessibilityHidden(growth >= 1)
                        .transition(.opacity)
                    if growth > 0 {
                        TrackpadSurface().opacity(growth)
                    }
                } else {
                    TrackpadSurface().transition(.opacity)
                }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Works like a Mac trackpad."),
                    deckLayout: layout,
                    deckShowsKeys: showsKeys,
                    trackpadFrames: trackpad.map(CGRect.init)
                )
                if !trackpad.isEmpty {
                    TrackpadButton(session: session, showsKeys: showsKeys)
                        .placed(at: layout.trackpadButton)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: growth)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsKeys)
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Edge to edge, like the system keyboard: the side strips the system keeps for its bars (the
        // closed iPhone Duo's) or its corners hold keys and trackpad too, not just the background.
        .ignoresSafeArea(.container, edges: .horizontal)
        // The deck is content, like a keyboard: an opaque surface, not glass.
        .background {
            Color(uiColor: .secondarySystemBackground)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityIdentifier("input-deck")
                .accessibilityHidden(false)
        }
    }
}

private extension View {
    /// Puts the view at `rect` of a top-leading `ZStack`.
    func placed(at rect: ViewRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .offset(x: rect.x, y: rect.y)
    }
}

/// The look of a trackpad on the deck, whatever its size. Touches are the deck's ``InputCapture``'s,
/// which lies over all of it; what it declines goes to the keys, never to this.
private struct TrackpadSurface: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: .tertiarySystemBackground))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator, lineWidth: 0.5) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Goes between the Mac keyboard and the trackpad alone, with the glyphs the keyboard control has
/// for the two. It lies on the trackpad, in the same place either way; a finger moving the pointer
/// passes over it, and only one that starts on it presses it.
private struct TrackpadButton: View {
    let session: SessionModel
    let showsKeys: Bool

    var body: some View {
        let panel: InputPanel = showsKeys ? .trackpad : .deckKeyboard
        let symbol = ControlStrip.symbol(for: panel)
        Button {
            session.setInputPanel(panel)
        } label: {
            Image(systemName: symbol)
                .font(.system(.callout, design: .rounded).weight(.medium))
        }
        .buttonStyle(KeyCapButtonStyle())
        // The button is as small as a key, so it stops growing where the keys' legends do.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(panel.title)
        .accessibilityShowsLargeContentViewer { Label(panel.title, systemImage: symbol) }
        .accessibilityIdentifier(showsKeys ? "expand-trackpad" : "show-mac-keyboard")
    }
}
