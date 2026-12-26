import AppKit
import Carbon
import ApplicationServices
import IOKit.hid
import ServiceManagement
import os

func tr(_ english: String, _ russian: String) -> String {
    let language = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
        ?? Locale.preferredLanguages.first ?? "en"
    return language.hasPrefix("ru") ? russian : english
}

// Resolve private HIToolbox entry points at runtime. If they disappear in a
// future macOS release, the native Fn action stays untouched.
final class GlobeAction {
    private typealias GetAction = @convention(c) () -> Int32
    private typealias SetAction = @convention(c) (Int32) -> Void
    private typealias Invalidate = @convention(c) () -> Void
    private let library: UnsafeMutableRawPointer
    private let getter: GetAction
    private let setter: SetAction
    private let invalidate: Invalidate?

    init?() {
        let path = "/System/Library/Frameworks/Carbon.framework/Versions/A/Frameworks/HIToolbox.framework/Versions/A/HIToolbox"
        guard let library = dlopen(path, RTLD_LAZY) else { return nil }
        guard let get = dlsym(library, "TISGetFnUsageType"),
              let set = dlsym(library, "TISUpdateFnUsageType") else {
            dlclose(library)
            return nil
        }
        self.library = library
        getter = unsafeBitCast(get, to: GetAction.self)
        setter = unsafeBitCast(set, to: SetAction.self)
        invalidate = dlsym(library, "_InvalidateAllSelectedInputSourceState").map {
            unsafeBitCast($0, to: Invalidate.self)
        }
    }

    var value: Int32 { getter() }
    func set(_ value: Int32) { setter(value) }
    func refreshInputSources() { invalidate?() }
    deinit { dlclose(library) }
}

final class InputSwitcher {
    private let savedActionKey = "OriginalGlobeAction"
    private let action = GlobeAction()
    private let logger = Logger(subsystem: "io.github.copcaress.globetap", category: "Globe")
    private var manager: IOHIDManager?
    private var pressedElement: IOHIDElement?
    private var pressedAt: TimeInterval?
    private var activity: NSObjectProtocol?

    var isRunning: Bool { manager != nil }
    var isSupported: Bool { action != nil }
    var systemActionChanged: Bool { isRunning && action?.value != 0 }

    func start() -> Bool {
        guard !isRunning else { return true }
        guard let action, CGPreflightListenEventAccess() else {
            stop()
            return false
        }

        let hid = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let keyboardMatch = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard
        ] as CFDictionary
        // Apple Vendor Top Case / KeyboardFn. Subscribe only to Fn values.
        let fnMatch = [
            kIOHIDElementUsagePageKey: 0xff,
            kIOHIDElementUsageKey: 0x03
        ] as CFDictionary
        IOHIDManagerSetDeviceMatching(hid, keyboardMatch)
        IOHIDManagerSetInputValueMatching(hid, fnMatch)
        IOHIDManagerRegisterInputValueCallback(hid, { context, result, _, value in
            guard result == kIOReturnSuccess, let context else { return }
            Unmanaged<InputSwitcher>.fromOpaque(context).takeUnretainedValue().handleFn(value)
        }, Unmanaged.passUnretained(self).toOpaque())
        let result = IOHIDManagerOpen(hid, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            logger.error("Keyboard HID open failed: \(result)")
            stop()
            return false
        }
        manager = hid
        IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        // A keyboard must be present. The Apple Fn value can be exposed
        // through a vendor collection even when its element is not returned
        // by IOHIDDeviceCopyMatchingElements on a keyboard interface.
        guard let connected = IOHIDManagerCopyDevices(hid) as? Set<IOHIDDevice>, !connected.isEmpty else {
            logger.error("No keyboard found")
            stop()
            return false
        }

        let previous = action.value
        let defaults = UserDefaults.standard
        if previous != 0 || defaults.object(forKey: savedActionKey) == nil {
            defaults.set(Int(previous), forKey: savedActionKey)
        }
        action.set(0)
        guard action.value == 0 else {
            stop()
            return false
        }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                        reason: "Globe keyboard switching")
        logger.notice("Globe switching enabled")
        return true
    }

    func stop() {
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        pressedAt = nil
        pressedElement = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil

        let defaults = UserDefaults.standard
        if let previous = defaults.object(forKey: savedActionKey) as? Int, let action {
            if action.value == 0 { action.set(Int32(previous)) }
            defaults.removeObject(forKey: savedActionKey)
        }
    }

    private func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let value = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }

    private func switchLayout() {
        action?.refreshInputSources()
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsEnabled as String: true,
            kTISPropertyInputSourceIsSelectCapable as String: true
        ] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), list.count > 1 else { return }

        let currentID = property(current, kTISPropertyInputSourceID)
        let index = list.firstIndex { property($0, kTISPropertyInputSourceID) == currentID }
        let next = list[((index ?? list.count - 1) + 1) % list.count]
        let result = TISSelectInputSource(next)
        logger.notice("Layout switch status: \(result)")
    }

    private func handleFn(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == 0xff, IOHIDElementGetUsage(element) == 0x03 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let otherModifiers: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand]

        if IOHIDValueGetIntegerValue(value) != 0 {
            pressedAt = flags.intersection(otherModifiers).isEmpty ? now : nil
            pressedElement = element
            return
        }
        guard let started = pressedAt, let original = pressedElement, CFEqual(original, element) else { return }
        pressedAt = nil
        pressedElement = nil
        guard flags.intersection(otherModifiers).isEmpty else { return }

        let duration = now - started
        guard duration >= 0, duration < 0.65 else { return }
        // Check timing only. GlobeTap never reads the actual other key.
        let interrupted = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].contains { type in
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) + 0.005 < duration
        }
        guard !interrupted else { return }
        switchLayout()
    }
}

private let inlineIndicatorKey = "TSMLanguageIndicatorEnabled" as CFString

private func inlineIndicatorEnabled() -> Bool {
    CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    let value = CFPreferencesCopyValue(inlineIndicatorKey, kCFPreferencesAnyApplication,
                                       kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    if let number = value as? NSNumber { return number.intValue != 0 }
    if let text = value as? String { return !["0", "false", "no"].contains(text.lowercased()) }
    return true
}

private func setInlineIndicatorEnabled(_ enabled: Bool) -> Bool {
    CFPreferencesSetValue(inlineIndicatorKey, NSNumber(value: enabled ? 1 : 0),
                          kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
        return false
    }
    // macOS keeps this per-user UI service alive between applications.
    // It relaunches on demand. Some running editors also cache the setting.
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
    task.arguments = ["-KILL", "CursorUIViewService"]
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    do {
        try task.run()
        task.waitUntilExit()
    } catch {
        // The global preference is still saved if the helper cannot restart.
    }
    return true
}

@MainActor final class GlobeTapApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let desiredKey = "SilentInputSwitching"
    private let switcher = InputSwitcher()
    private let loginService = SMAppService.mainApp
    private var item: NSStatusItem!
    private var timer: Timer?
    private var nextRetry = Date.distantPast
    private var desired: Bool {
        get { UserDefaults.standard.bool(forKey: desiredKey) }
        set { UserDefaults.standard.set(newValue, forKey: desiredKey) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = NSMenu()
        item.menu?.delegate = self
        item.menu?.autoenablesItems = false
        if !desired { switcher.stop() }
        update()
        if let menu = item.menu { menuWillOpen(menu) }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func update() {
        if switcher.systemActionChanged {
            desired = false
            switcher.stop()
        }
        if desired && !switcher.isRunning && Date() >= nextRetry {
            nextRetry = Date().addingTimeInterval(10)
            _ = switcher.start()
        }
        let symbol = switcher.isRunning ? "globe" : "globe.badge.chevron.backward"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "GlobeTap")
            ?? NSImage(systemSymbolName: "globe", accessibilityDescription: "GlobeTap")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "GlobeTap · " + (switcher.isRunning ? tr("Active", "Включён") : tr("Inactive", "Не активен"))
    }

    private func menuItem(_ title: String, _ action: Selector?, enabled: Bool = true) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.isEnabled = enabled
        return entry
    }

    func menuWillOpen(_ menu: NSMenu) {
        update()
        menu.removeAllItems()
        let state: String
        if switcher.isRunning { state = tr("GlobeTap is active", "GlobeTap включён") }
        else if !switcher.isSupported { state = tr("Unsupported macOS version", "Неподдерживаемая версия macOS") }
        else if desired && !CGPreflightListenEventAccess() { state = tr("Input Monitoring required", "Нужен мониторинг ввода") }
        else if desired { state = tr("Waiting for keyboard access", "Ожидает доступа к клавиатуре") }
        else { state = tr("GlobeTap is paused", "GlobeTap приостановлен") }
        menu.addItem(menuItem(state, nil, enabled: false))
        menu.addItem(.separator())
        let silent = menuItem(tr("Switch without popup", "Скрывать попап смены языка"), #selector(toggleSwitching),
                              enabled: switcher.isSupported)
        silent.state = switcher.isRunning ? .on : (desired ? .mixed : .off)
        menu.addItem(silent)
        let indicator = menuItem(tr("Show inline language indicator", "Показывать индикатор языка у курсора"), #selector(toggleIndicator))
        indicator.state = inlineIndicatorEnabled() ? .on : .off
        indicator.toolTip = tr("Reopen the text application if it cached the previous setting.", "Если индикатор не обновился, переоткройте текстовое приложение.")
        menu.addItem(indicator)
        menu.addItem(.separator())
        let login = menuItem(tr("Launch at Login", "Запускать при входе в систему"), #selector(toggleLogin))
        login.state = loginService.status == .enabled ? .on : (loginService.status == .requiresApproval ? .mixed : .off)
        menu.addItem(login)
        menu.addItem(menuItem(tr("Input Monitoring Settings…", "Настройки мониторинга ввода…"), #selector(openPermissionSettings)))
        menu.addItem(.separator())
        menu.addItem(menuItem(tr("Quit GlobeTap", "Выйти из GlobeTap"), #selector(quit)))
    }

    @objc private func toggleSwitching() {
        desired.toggle()
        if !desired {
            switcher.stop()
            update()
            return
        }
        nextRetry = .distantPast
        update()
        if !CGPreflightListenEventAccess() {
            _ = CGRequestListenEventAccess()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = tr("Allow Input Monitoring", "Разрешите мониторинг ввода")
            alert.informativeText = tr(
                "Open System Settings → Privacy & Security → Input Monitoring. Use + to add GlobeTap.app if it is missing, enable access, then quit and reopen GlobeTap. The switching option stays enabled while you finish setup.",
                "Откройте Системные настройки → Конфиденциальность и безопасность → Мониторинг ввода. Добавьте GlobeTap.app через +, если его нет в списке, включите доступ и перезапустите GlobeTap. Настройка переключения сохранится.")
            alert.addButton(withTitle: tr("Open Settings", "Открыть настройки"))
            alert.addButton(withTitle: tr("Later", "Позже"))
            if alert.runModal() == .alertFirstButtonReturn { openPermissionSettings() }
        }
    }

    @objc private func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleIndicator() {
        if !setInlineIndicatorEnabled(!inlineIndicatorEnabled()) {
            showError(tr("Could not save the language indicator setting.", "Не удалось сохранить настройку индикатора."))
        }
    }

    @objc private func toggleLogin() {
        do {
            switch loginService.status {
            case .enabled: try loginService.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try loginService.register()
            }
        } catch { showError(error.localizedDescription) }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "GlobeTap"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        switcher.stop()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = GlobeTapApp()
    app.delegate = delegate
    app.run()
}
