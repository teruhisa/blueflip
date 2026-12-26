import Carbon
import Combine
import Foundation

/// Pure state and routing logic for global hotkeys, separated from Carbon FFI for testability.
struct HotKeyRegistry {
    typealias Registrar = (_ keyCode: UInt32, _ modifiers: UInt32, _ hotKeyID: EventHotKeyID) -> OSStatus

    let signature: OSType
    private var nextID: UInt32 = 1
    private var handlers: [UInt32: () -> Void] = [:]
    private(set) var failedShortcuts: [String] = []

    init(signature: OSType = HotKeyCenter.signature) {
        self.signature = signature
    }

    var registeredCount: Int { handlers.count }

    @discardableResult
    mutating func register(
        keyCode: Int,
        modifiers: Int,
        label: String = "",
        registrar: Registrar,
        handler: @escaping () -> Void
    ) -> Bool {
        let id = nextID
        nextID &+= 1
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        let status = registrar(UInt32(keyCode), UInt32(modifiers), hotKeyID)
        guard status == noErr else {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !failedShortcuts.contains(trimmed) {
                failedShortcuts.append(trimmed)
            }
            return false
        }
        handlers[id] = handler
        return true
    }

    func dispatch(
        hotKeyID: EventHotKeyID,
        executor: (@escaping () -> Void) -> Void = { $0() }
    ) -> OSStatus {
        guard hotKeyID.signature == signature, let handler = handlers[hotKeyID.id] else {
            return OSStatus(eventNotHandledErr)
        }
        executor(handler)
        return noErr
    }
}

/// Minimal global hotkey support via Carbon's RegisterEventHotKey (no Accessibility permission needed).
@MainActor
final class HotKeyCenter: ObservableObject {
    nonisolated static let signature: OSType = 0x4246_4C50 /* 'BFLP' */
    static let shared = HotKeyCenter()

    @Published private(set) var failedShortcuts: [String] = []

    private var registry = HotKeyRegistry(signature: HotKeyCenter.signature)
    private var refs: [EventHotKeyRef] = []
    private var installed = false
    private let customRegistrar: HotKeyRegistry.Registrar?

    convenience init() {
        self.init(registrar: nil)
    }

    init(registrar: HotKeyRegistry.Registrar?) {
        self.customRegistrar = registrar
    }

    @discardableResult
    func register(
        keyCode: Int,
        modifiers: Int,
        label: String = "",
        handler: @escaping () -> Void
    ) -> Bool {
        if customRegistrar == nil, !installed {
            installHandler()
        }

        var ref: EventHotKeyRef?
        var lastStatus: OSStatus = noErr
        let registrar: HotKeyRegistry.Registrar = customRegistrar ?? { code, mods, hotKeyID in
            let status = RegisterEventHotKey(
                code,
                mods,
                hotKeyID,
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if status == noErr, ref == nil {
                return OSStatus(paramErr)
            }
            return status
        }

        let registered = registry.register(
            keyCode: keyCode,
            modifiers: modifiers,
            label: label,
            registrar: { code, mods, hotKeyID in
                let status = registrar(code, mods, hotKeyID)
                lastStatus = status
                return status
            },
            handler: handler
        )

        if registered {
            if let ref { refs.append(ref) }
        } else {
            failedShortcuts = registry.failedShortcuts
            let name = label.isEmpty ? "keyCode \(keyCode)" : label
            NSLog("BlueFlip: failed to register hotkey \(name) (\(lastStatus))")
        }
        return registered
    }

    func handleEvent(
        hotKeyID: EventHotKeyID,
        executor: (@escaping () -> Void) -> Void = { handler in
            DispatchQueue.main.async { handler() }
        }
    ) -> OSStatus {
        registry.dispatch(hotKeyID: hotKeyID, executor: executor)
    }

    private func installHandler() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                HotKeyCenter.shared.handleEvent(hotKeyID: hotKeyID)
            }
        }, 1, &spec, nil, nil)
        if status == noErr {
            installed = true
        } else {
            NSLog("BlueFlip: failed to install hotkey event handler (\(status))")
        }
    }
}
