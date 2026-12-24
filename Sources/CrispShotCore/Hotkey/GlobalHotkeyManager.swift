import Carbon.HIToolbox
import Foundation

public enum GlobalHotkeyAction: UInt32, CaseIterable {
    case captureScreenshot = 1
    case startRecording = 2
    case stopRecording = 3
    case undoVideoDrawing = 4
    case clearVideoDrawings = 5
    case scrollCapture = 6
}

/// Registers multiple global system-wide hotkeys via Carbon's RegisterEventHotKey.
/// Supports deduplication when Start/Stop share the same toggle key combination.
public final class GlobalHotkeyManager {
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var eventHandlerRef: EventHandlerRef?

    private static let signature: OSType = 0x43525350 // 'CRSP'

    public init() {}

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    public func registerAll(_ bindings: [(id: UInt32, hotkey: HotkeyConfiguration, handler: () -> Void)]) {
        installHandlerIfNeeded()
        unregisterAll()

        // If two bindings share the exact same key combo (e.g. Start & Stop toggle),
        // chain them into a single Carbon registration so RegisterEventHotKey doesn't conflict.
        var grouped: [HotkeyConfiguration: (id: UInt32, callbacks: [() -> Void])] = [:]
        var order: [HotkeyConfiguration] = []

        for binding in bindings {
            if var existing = grouped[binding.hotkey] {
                existing.callbacks.append(binding.handler)
                grouped[binding.hotkey] = existing
            } else {
                grouped[binding.hotkey] = (binding.id, [binding.handler])
                order.append(binding.hotkey)
            }
        }

        for combo in order {
            guard let entry = grouped[combo] else { continue }
            let id = EventHotKeyID(signature: Self.signature, id: entry.id)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.carbonModifiers,
                id,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                hotKeyRefs[entry.id] = ref
                handlers[entry.id] = {
                    for cb in entry.callbacks { cb() }
                }
            }
        }
    }

    public func unregisterAll() {
        for (_, ref) in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        handlers.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handler: EventHandlerRef?

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData, let eventRef else {
                    return OSStatus(eventNotHandledErr)
                }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr,
                      hotKeyID.signature == GlobalHotkeyManager.signature else {
                    return OSStatus(eventNotHandledErr)
                }

                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                let firedID = hotKeyID.id
                DispatchQueue.main.async {
                    manager.handlers[firedID]?()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &handler
        )

        if status == noErr {
            self.eventHandlerRef = handler
        }
    }
}
