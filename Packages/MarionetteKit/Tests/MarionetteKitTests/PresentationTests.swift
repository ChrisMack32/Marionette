// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import MarionetteKit
import RemoteDesktopCore
import Testing

@Suite struct PresentationTests {
    @Test func aFailureWithoutAHostNamesNoEmptyQuotes() {
        let message = ConnectionFailure.unreachable(host: "", detail: "").message
        #expect(!message.contains("“”"))
        #expect(message.hasPrefix("The computer didn’t respond."))
        #expect(ConnectionFailure.unreachable(host: "studio.local", detail: "").message.hasPrefix("“studio.local” didn’t respond."))
    }

    @Test func anEmptyDetailLeavesNoTrailingSpace() {
        let failures: [ConnectionFailure] = [.tunnelFailed(detail: ""), .protocolViolation(detail: "")]
        for failure in failures {
            #expect(failure.message.hasSuffix("."), "\(failure)")
        }
        #expect(DisconnectReason.protocolViolation(detail: "").message.hasSuffix("."))
    }

    @Test func anEmptyReasonFromTheRemoteComputerIsReplacedWithOneThatSaysSomething() {
        #expect(DisconnectReason.remoteClosed(detail: "").message == DisconnectReason.remoteClosed(detail: nil).message)
        #expect(DisconnectReason.remoteClosed(detail: "Logged out.").message == "Logged out.")
    }

    @Test func transportFailuresAreWorded() {
        let failures: [TransportError] = [.timedOut, .closed, .localNetworkDenied, .addressInUse(port: 5900)]
        for failure in failures {
            #expect(failure.explanation.hasSuffix("."), "\(failure)")
            #expect(!failure.explanation.contains("("), "\(failure)")
        }
    }
}
