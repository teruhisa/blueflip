import Carbon
import XCTest
@testable import BlueFlip

final class HotKeysTests: XCTestCase {
    func testSignatureMatchesFourCharCodeBFLP() {
        XCTAssertEqual(HotKeyCenter.signature, 0x4246_4C50)
    }

    func testMatchingSignatureAndRegisteredIDDispatchesAndReturnsNoErr() {
        var registry = HotKeyRegistry()
        var registeredID: EventHotKeyID?
        var firedCount = 0

        let ok = registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, hotKeyID in
                registeredID = hotKeyID
                return noErr
            },
            handler: { firedCount += 1 }
        )

        XCTAssertTrue(ok)
        XCTAssertEqual(registry.registeredCount, 1)
        XCTAssertTrue(registry.failedShortcuts.isEmpty)
        XCTAssertEqual(registeredID?.signature, HotKeyCenter.signature)

        let status = registry.dispatch(hotKeyID: EventHotKeyID(signature: HotKeyCenter.signature, id: registeredID!.id))
        XCTAssertEqual(status, noErr)
        XCTAssertEqual(firedCount, 1)
    }

    func testMismatchedSignatureDoesNotFireHandlerAndReturnsEventNotHandledErr() {
        var registry = HotKeyRegistry()
        var registeredID: EventHotKeyID?
        var firedCount = 0

        registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, hotKeyID in
                registeredID = hotKeyID
                return noErr
            },
            handler: { firedCount += 1 }
        )

        let foreignSignature: OSType = 0x4F54_4852 // 'OTHR'
        let foreignEvent = EventHotKeyID(signature: foreignSignature, id: registeredID!.id)
        let status = registry.dispatch(hotKeyID: foreignEvent)

        XCTAssertEqual(status, OSStatus(eventNotHandledErr))
        XCTAssertEqual(firedCount, 0)
    }

    func testUnknownIDWithMatchingSignatureReturnsEventNotHandledErr() {
        var registry = HotKeyRegistry()
        var firedCount = 0

        registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, _ in noErr },
            handler: { firedCount += 1 }
        )

        let unknownEvent = EventHotKeyID(signature: HotKeyCenter.signature, id: 999)
        let status = registry.dispatch(hotKeyID: unknownEvent)

        XCTAssertEqual(status, OSStatus(eventNotHandledErr))
        XCTAssertEqual(firedCount, 0)
    }

    func testFailedRegistrationDoesNotStoreHandlerAndRecordsFailedLabel() {
        var registry = HotKeyRegistry()
        var attemptedID: EventHotKeyID?
        var firedCount = 0

        let ok = registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, hotKeyID in
                attemptedID = hotKeyID
                return OSStatus(eventHotKeyExistsErr)
            },
            handler: { firedCount += 1 }
        )

        XCTAssertFalse(ok)
        XCTAssertEqual(registry.registeredCount, 0)
        XCTAssertEqual(registry.failedShortcuts, ["⌃⌥⌘G"])

        let status = registry.dispatch(hotKeyID: EventHotKeyID(signature: HotKeyCenter.signature, id: attemptedID!.id))
        XCTAssertEqual(status, OSStatus(eventNotHandledErr))
        XCTAssertEqual(firedCount, 0)
    }

    func testFailedRegistrationSkipsBlankLabelsAndAvoidsDuplicates() {
        var registry = HotKeyRegistry()

        registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: cmdKey,
            label: "",
            registrar: { _, _, _ in OSStatus(eventHotKeyExistsErr) },
            handler: {}
        )
        registry.register(
            keyCode: kVK_ANSI_R,
            modifiers: cmdKey,
            label: "   ",
            registrar: { _, _, _ in OSStatus(eventHotKeyExistsErr) },
            handler: {}
        )
        registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, _ in OSStatus(eventHotKeyExistsErr) },
            handler: {}
        )
        registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, _ in OSStatus(eventHotKeyExistsErr) },
            handler: {}
        )

        XCTAssertEqual(registry.failedShortcuts, ["⌃⌥⌘G"])
    }

    func testMixedSuccessAndFailureRegistrationsRouteOnlySucceededHandlers() {
        var registry = HotKeyRegistry()
        var capturedIDs: [EventHotKeyID] = []
        var grabCount = 0
        var releaseCount = 0

        let firstOK = registry.register(
            keyCode: kVK_ANSI_G,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘G",
            registrar: { _, _, id in
                capturedIDs.append(id)
                return OSStatus(eventHotKeyExistsErr)
            },
            handler: { grabCount += 1 }
        )
        let secondOK = registry.register(
            keyCode: kVK_ANSI_R,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘R",
            registrar: { _, _, id in
                capturedIDs.append(id)
                return noErr
            },
            handler: { releaseCount += 1 }
        )

        XCTAssertFalse(firstOK)
        XCTAssertTrue(secondOK)
        XCTAssertEqual(capturedIDs.count, 2)
        XCTAssertNotEqual(capturedIDs[0].id, capturedIDs[1].id)
        XCTAssertEqual(registry.registeredCount, 1)
        XCTAssertEqual(registry.failedShortcuts, ["⌃⌥⌘G"])

        XCTAssertEqual(registry.dispatch(hotKeyID: capturedIDs[0]), OSStatus(eventNotHandledErr))
        XCTAssertEqual(registry.dispatch(hotKeyID: capturedIDs[1]), noErr)
        XCTAssertEqual(grabCount, 0)
        XCTAssertEqual(releaseCount, 1)
    }

    @MainActor
    func testHotKeyCenterPublishesFailedShortcutsAndValidatesSignatureOnHandleEvent() {
        var recordedIDs: [EventHotKeyID] = []
        let center = HotKeyCenter(registrar: { code, _, hotKeyID in
            recordedIDs.append(hotKeyID)
            return code == UInt32(kVK_ANSI_G) ? OSStatus(eventHotKeyExistsErr) : noErr
        })

        var grabFired = false
        var releaseFired = false

        let grabOK = center.register(
            keyCode: kVK_ANSI_G,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘G"
        ) { grabFired = true }

        let releaseOK = center.register(
            keyCode: kVK_ANSI_R,
            modifiers: controlKey | optionKey | cmdKey,
            label: "⌃⌥⌘R"
        ) { releaseFired = true }

        XCTAssertFalse(grabOK)
        XCTAssertTrue(releaseOK)
        XCTAssertEqual(center.failedShortcuts, ["⌃⌥⌘G"])

        // Failed registration ID must not fire
        XCTAssertEqual(
            center.handleEvent(hotKeyID: recordedIDs[0], executor: { $0() }),
            OSStatus(eventNotHandledErr)
        )
        // Foreign signature with valid ID must not fire
        XCTAssertEqual(
            center.handleEvent(
                hotKeyID: EventHotKeyID(signature: 0x4142_4344, id: recordedIDs[1].id),
                executor: { $0() }
            ),
            OSStatus(eventNotHandledErr)
        )
        // Valid signature + valid registered ID must fire
        XCTAssertEqual(
            center.handleEvent(hotKeyID: recordedIDs[1], executor: { $0() }),
            noErr
        )
        XCTAssertFalse(grabFired)
        XCTAssertTrue(releaseFired)
    }
}
