import IOBluetooth
import XCTest
@testable import BlueFlip

final class DeviceCategoryTests: XCTestCase {
    // MARK: - DeviceCategoryClassifier

    func testClassifiesAudioMajorDevicesAndSymbols() {
        let headphones = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Studio Headphones",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorAudio)
        ))
        XCTAssertEqual(headphones, DeviceClassification(category: .audio, symbolName: "headphones"))

        let speaker = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Living Room",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorAudio),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorAudioLoudspeaker)
        ))
        XCTAssertEqual(speaker, DeviceClassification(category: .audio, symbolName: "speaker.wave.2"))

        let mic = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Podcast Input",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorAudio),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorAudioMicrophone)
        ))
        XCTAssertEqual(mic, DeviceClassification(category: .audio, symbolName: "mic"))
    }

    func testClassifiesPeripheralMajorDevicesAndSubtypes() {
        let trackpad = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Magic Trackpad",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPeripheral),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorPeripheral1Pointing)
        ))
        XCTAssertEqual(trackpad, DeviceClassification(category: .input, symbolName: "rectangle.and.hand.point.up.left"))

        let mouse = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "MX Master 3S",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPeripheral),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorPeripheral1Pointing)
        ))
        XCTAssertEqual(mouse, DeviceClassification(category: .input, symbolName: "computermouse"))

        let keyboard = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Keychron Q1",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPeripheral),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorPeripheral1Keyboard)
        ))
        XCTAssertEqual(keyboard, DeviceClassification(category: .input, symbolName: "keyboard"))

        let gamepad = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Controller",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPeripheral),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorPeripheral2Gamepad)
        ))
        XCTAssertEqual(gamepad, DeviceClassification(category: .input, symbolName: "gamecontroller"))
    }

    func testClassifiesRenamedMagicTrackpadWithDigitizerTabletMinorClass() {
        // Apple Magic Trackpad reports minor class 0x25 (Pointing 0x20 | DigitizerTablet 0x05).
        let renamedTrackpad = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Work Desk Pad",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPeripheral),
            deviceClassMinor: 0x25
        ))
        XCTAssertEqual(
            renamedTrackpad,
            DeviceClassification(category: .input, symbolName: "rectangle.and.hand.point.up.left")
        )

        let bareDigitizer = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Drawing Surface",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPeripheral),
            deviceClassMinor: UInt32(kBluetoothDeviceClassMinorPeripheral2DigitizerTablet)
        ))
        XCTAssertEqual(
            bareDigitizer,
            DeviceClassification(category: .input, symbolName: "rectangle.and.hand.point.up.left")
        )
    }

    func testClassifiesModernInputAndAudioPeripheralsByName() {
        let unclassified = UInt32(kBluetoothDeviceClassMajorUnclassified)

        let mxMechanical = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "MX Mechanical",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(mxMechanical, DeviceClassification(category: .input, symbolName: "keyboard"))

        let nuphy = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "NuPhy Air75",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(nuphy, DeviceClassification(category: .input, symbolName: "keyboard"))

        let lofree = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Lofree Flow",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(lofree, DeviceClassification(category: .input, symbolName: "keyboard"))

        let ergoK860 = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "ERGO K860",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(ergoK860, DeviceClassification(category: .input, symbolName: "keyboard"))

        let streamDeck = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Stream Deck",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(streamDeck, DeviceClassification(category: .input, symbolName: "keyboard"))

        let wacom = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Wacom Intuos Pro",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(wacom, DeviceClassification(category: .input, symbolName: "rectangle.and.hand.point.up.left"))

        let logitechLift = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Logitech Lift",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(logitechLift, DeviceClassification(category: .input, symbolName: "computermouse"))

        let sonosRoam = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Sonos Roam",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(sonosRoam, DeviceClassification(category: .audio, symbolName: "speaker.wave.2"))

        let stanmore = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Marshall Stanmore III",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(stanmore, DeviceClassification(category: .audio, symbolName: "speaker.wave.2"))

        let marshall = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Marshall Major IV",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(marshall, DeviceClassification(category: .audio, symbolName: "headphones"))

        let jbl = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "JBL Live Pro 2",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(jbl, DeviceClassification(category: .audio, symbolName: "headphones"))

        let soundcore = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Soundcore Space Q45",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(soundcore, DeviceClassification(category: .audio, symbolName: "headphones"))

        let bangOlufsen = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Bang & Olufsen Beoplay EX",
            deviceClassMajor: unclassified
        ))
        XCTAssertEqual(bangOlufsen, DeviceClassification(category: .audio, symbolName: "headphones"))
    }

    func testClassifiesComputersPhonesAndWearables() {
        let mac = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Work Mac",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorComputer)
        ))
        XCTAssertEqual(mac, DeviceClassification(category: .devices, symbolName: "laptopcomputer"))

        let phone = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Work Phone",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorPhone)
        ))
        XCTAssertEqual(phone, DeviceClassification(category: .devices, symbolName: "iphone"))

        let watch = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Wrist Device",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorWearable)
        ))
        XCTAssertEqual(watch, DeviceClassification(category: .devices, symbolName: "applewatch"))

        let audioWearable = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "OpenRun",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorWearable),
            serviceClassMajor: UInt32(kBluetoothServiceClassMajorAudio)
        ))
        XCTAssertEqual(audioWearable, DeviceClassification(category: .audio, symbolName: "headphones"))
    }

    func testNameHeuristicsAndWhitespaceNormalization() {
        let nbspTrackpad = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Magic\u{00A0}Trackpad",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorUnclassified)
        ))
        XCTAssertEqual(nbspTrackpad, DeviceClassification(category: .input, symbolName: "rectangle.and.hand.point.up.left"))

        let airpods = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "AirPods Pro",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorUnclassified)
        ))
        XCTAssertEqual(airpods, DeviceClassification(category: .audio, symbolName: "headphones"))

        let ipad = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "iPad Pro",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorMiscellaneous)
        ))
        XCTAssertEqual(ipad, DeviceClassification(category: .devices, symbolName: "ipad"))

        // Whole-word guard: "mic" should match "Desk Mic" but not "Ceramic Lamp".
        let deskMic = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Desk Mic",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorUnclassified)
        ))
        XCTAssertEqual(deskMic, DeviceClassification(category: .audio, symbolName: "mic"))

        let ceramic = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Ceramic Lamp",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorUnclassified)
        ))
        XCTAssertEqual(ceramic, DeviceClassification(category: .other, symbolName: DeviceCategory.other.symbolName))
    }

    func testUnclassifiedServiceAudioFallback() {
        let result = DeviceCategoryClassifier.classify(BluetoothDeviceDescriptor(
            name: "Mystery Box",
            deviceClassMajor: UInt32(kBluetoothDeviceClassMajorUnclassified),
            serviceClassMajor: UInt32(kBluetoothServiceClassMajorAudio)
        ))
        XCTAssertEqual(result, DeviceClassification(category: .audio, symbolName: "headphones"))
    }

    // MARK: - DeviceCategoryGrouper

    func testMergeAndGroupIncludesUnpairedRememberedAndRespectsHiddenRules() {
        let paired: [DeviceInfo] = [
            DeviceInfo(address: "aa-bb-cc-dd-ee-01", name: "MX Master 3S", isConnected: false, category: .input, symbolName: "computermouse"),
            DeviceInfo(address: "aa-bb-cc-dd-ee-02", name: "Magic Trackpad", isConnected: true, category: .input, symbolName: "rectangle.and.hand.point.up.left"),
            DeviceInfo(address: "aa-bb-cc-dd-ee-03", name: "Noisy Neighbor TV", isConnected: false, category: .other, symbolName: "dot.radiowaves.left.and.right"),
            DeviceInfo(address: "aa-bb-cc-dd-ee-04", name: "Studio Headphones", isConnected: true, category: .audio, symbolName: "headphones"),
        ]

        let remembered: [RememberedDevice] = [
            RememberedDevice(address: "aa-bb-cc-dd-ee-02", name: "Magic Trackpad", category: .input, symbolName: "rectangle.and.hand.point.up.left"),
            // Currently unpaired remembered device with no stored category -> falls back to name classifier
            RememberedDevice(address: "aa-bb-cc-dd-ee-05", name: "Magic Keyboard", category: nil, symbolName: nil),
        ]

        // Hide both a normal paired device (should hide) and a starred device (must NOT hide).
        let hidden: Set<String> = ["aa-bb-cc-dd-ee-03", "aa-bb-cc-dd-ee-02"]

        let groups = DeviceCategoryGrouper.mergeAndGroup(
            paired: paired,
            remembered: remembered,
            hiddenAddresses: hidden
        )

        XCTAssertEqual(groups.map(\.category), [.input, .audio])

        let inputGroup = groups[0]
        XCTAssertEqual(inputGroup.connectedCount, 1)
        // Expected order in Input: connected first (Magic Trackpad), then switchable (Magic Keyboard), then non-switchable (MX Master 3S)
        XCTAssertEqual(inputGroup.devices.map(\.name), ["Magic Trackpad", "Magic Keyboard", "MX Master 3S"])
        XCTAssertTrue(inputGroup.devices[0].isPrimarySwitchable)
        XCTAssertFalse(inputGroup.devices[1].isPrimarySwitchable)
        XCTAssertFalse(inputGroup.devices[1].isPaired)
        XCTAssertTrue(inputGroup.devices[1].isSwitchable)
        XCTAssertEqual(inputGroup.devices[1].symbolName, "keyboard")

        let audioGroup = groups[1]
        XCTAssertEqual(audioGroup.connectedCount, 1)
        XCTAssertEqual(audioGroup.devices.map(\.name), ["Studio Headphones"])
    }
}
