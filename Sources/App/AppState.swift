//
//  AppState.swift
//  VKey
//
//  Single source of truth for the UI. Mirrors the engine's C globals and
//  UserDefaults, and reacts to engine-driven changes (hotkey switch,
//  smart switch, auto switch) through VKStateDidChangeNotification.
//

import AppKit
import Carbon
import Combine
import ServiceManagement
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case typing, autoSwitch, system, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .typing: return "Bộ gõ"
        case .autoSwitch: return "Tự chuyển"
        case .system: return "Hệ thống"
        case .about: return "Giới thiệu"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    static var isJISKeyboard: Bool {
        KBGetLayoutType(Int16(LMGetKbdType())) == kKeyboardJIS
    }

    static let telexStyleNames = ["Telex", "Telex đơn giản 1", "Telex đơn giản 2"]

    private let defaults = UserDefaults.standard
    private var suppressCallbacks = false

    @Published var selectedPage: SettingsPage = .typing
    @Published var accessibilityGranted = true

    // MARK: Core state

    @Published var isVietnamese: Bool {
        didSet {
            guard !suppressCallbacks, isVietnamese != (vLanguage == 1) else { return }
            VKBridge.setLanguage(isVietnamese ? 1 : 0)
        }
    }

    @Published var telexStyle: Int {
        didSet {
            guard !suppressCallbacks, telexStyle != Int(vTelexStyle) else { return }
            VKBridge.setTelexStyle(Int32(telexStyle))
        }
    }

    // MARK: Switch hotkey (bitfield, see Engine.h)

    @Published var switchKeyStatus: Int32 {
        didSet {
            guard !suppressCallbacks else { return }
            vSwitchKeyStatus = switchKeyStatus
            VKBridge.persistSwitchKeyStatus()
        }
    }

    @Published var keyboardMode: Int {
        didSet {
            guard !suppressCallbacks else { return }
            defaults.set(keyboardMode, forKey: "vKeyboardMode")
            VKBridge.setKeyboardMode(Int32(clamping: keyboardMode))
        }
    }
    @Published private(set) var hardwareKeyboardIsJIS: Bool
    @Published private(set) var inputSourceIsLatin: Bool

    // MARK: Auto-switch options

    @Published var autoSwitchByTyping: Bool {
        didSet {
            guard !suppressCallbacks else { return }
            defaults.set(autoSwitchByTyping ? 1 : 0, forKey: "AutoSwitchByTyping")
            VKBridge.reloadAutoSwitchSettings()
            frontAppAutoSwitch = VKBridge.autoSwitchEnabledForFrontApp()
        }
    }

    @Published var pauseAutoAfterManual: Bool {
        didSet {
            guard !suppressCallbacks else { return }
            vPauseAutoAfterManual = pauseAutoAfterManual ? 1 : 0
            defaults.set(pauseAutoAfterManual ? 1 : 0, forKey: "PauseAutoAfterManual")
            VKBridge.reloadAutoSwitchSettings()
        }
    }

    @Published var useSmartSwitchKey: Bool {
        didSet { set("UseSmartSwitchKey", &vUseSmartSwitchKey, useSmartSwitchKey) }
    }

    @Published private(set) var frontAppAutoSwitch: Bool = true

    func setFrontAppAutoSwitch(_ enabled: Bool) {
        VKBridge.setAutoSwitchForFrontApp(enabled)
        frontAppAutoSwitch = VKBridge.autoSwitchEnabledForFrontApp()
    }

    // MARK: Spelling & JIS options

    @Published var modernOrthography: Bool {
        didSet { set("ModernOrthography", &vUseModernOrthography, modernOrthography) }
    }
    @Published var checkSpelling: Bool {
        didSet { set("Spelling", &vCheckSpelling, checkSpelling); VKBridge.spellCheckingChanged() }
    }
    @Published var restoreIfWrongSpelling: Bool {
        didSet { set("RestoreIfInvalidWord", &vRestoreIfWrongSpelling, restoreIfWrongSpelling) }
    }
    @Published var teencode: Bool {
        didSet { set("Teencode", &vTeencode, teencode) }
    }
    @Published var useJISLanguageKeys: Bool {
        didSet { set("vUseJISLanguageKeys", &vUseJISLanguageKeys, useJISLanguageKeys) }
    }

    // MARK: System & compatibility options

    @Published var fixRecommendBrowser: Bool {
        didSet { set("FixRecommendBrowser", &vFixRecommendBrowser, fixRecommendBrowser) }
    }
    @Published var fixSpotlight: Bool {
        didSet {
            set("vFixSpotlight", &vFixSpotlight, fixSpotlight)
            set("vUseAXReplacement", &vUseAXReplacement, fixSpotlight)
        }
    }
    @Published var otherLanguage: Bool {
        didSet { set("vOtherLanguage", &vOtherLanguage, otherLanguage) }
    }
    @Published var performLayoutCompat: Bool {
        didSet { set("vPerformLayoutCompat", &vPerformLayoutCompat, performLayoutCompat) }
    }

    /// Apps where VKey is fully bypassed ("loại trừ"): the engine passes every
    /// keystroke through untouched.
    @Published var excludedApps: [String] {
        didSet {
            defaults.set(excludedApps, forKey: "axExcludeApps")
            VKBridge.reloadExcludedApps()
            recomputeCurrentAppExcluded()
        }
    }

    /// The frontmost non-VKey app right now — drives the menu-bar items and
    /// the icon's excluded state. Transient (not persisted).
    @Published private(set) var frontAppBundleID: String?
    @Published private(set) var frontAppName: String?
    @Published private(set) var currentAppExcluded: Bool = false

    @Published var grayIcon: Bool {
        didSet { if !suppressCallbacks { defaults.set(grayIcon, forKey: "GrayIcon") } }
    }

    @Published var showIconOnDock: Bool {
        didSet {
            guard !suppressCallbacks else { return }
            defaults.set(showIconOnDock, forKey: "vShowIconOnDock")
            NSApp.setActivationPolicy(showIconOnDock ? .regular : .accessory)
        }
    }

    @Published var showUIOnStartup: Bool {
        didSet { if !suppressCallbacks { defaults.set(showUIOnStartup, forKey: "ShowUIOnStartup") } }
    }

    @Published var runOnStartup: Bool {
        didSet {
            guard !suppressCallbacks else { return }
            do {
                if runOnStartup {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("VKey: SMAppService error: \(error)")
                suppressCallbacks = true
                runOnStartup = SMAppService.mainApp.status == .enabled
                suppressCallbacks = false
            }
        }
    }

    // MARK: Init

    private init() {
        AppState.registerDefaultSettings()

        keyboardMode = defaults.integer(forKey: "vKeyboardMode")
        hardwareKeyboardIsJIS = VKBridge.lastHardwareKeyboardIsJIS()
        inputSourceIsLatin = VKBridge.inputSourceIsLatin()
        isVietnamese = defaults.integer(forKey: "InputMethod") == 1

        if defaults.object(forKey: "TelexStyle") != nil {
            telexStyle = min(max(defaults.integer(forKey: "TelexStyle"), 0), 2)
        } else if defaults.object(forKey: "InputType") != nil {
            let legacy = defaults.integer(forKey: "InputType")
            let migrated = (legacy == 2) ? 1 : (legacy == 3 ? 2 : 0)
            defaults.set(migrated, forKey: "TelexStyle")
            telexStyle = migrated
        } else {
            telexStyle = 0
        }

        var status = Int32(truncatingIfNeeded: defaults.integer(forKey: "SwitchKeyStatus"))
        if status == 0 { status = Int32(VKEY_DEFAULT_SWITCH_STATUS) }
        switchKeyStatus = status

        autoSwitchByTyping = defaults.integer(forKey: "AutoSwitchByTyping") != 0
        pauseAutoAfterManual = defaults.integer(forKey: "PauseAutoAfterManual") != 0
        useSmartSwitchKey = defaults.integer(forKey: "UseSmartSwitchKey") != 0

        modernOrthography = defaults.integer(forKey: "ModernOrthography") != 0
        checkSpelling = defaults.integer(forKey: "Spelling") != 0
        restoreIfWrongSpelling = defaults.integer(forKey: "RestoreIfInvalidWord") != 0
        teencode = defaults.integer(forKey: "Teencode") != 0
        useJISLanguageKeys = defaults.integer(forKey: "vUseJISLanguageKeys") != 0

        fixRecommendBrowser = defaults.integer(forKey: "FixRecommendBrowser") != 0
        fixSpotlight = defaults.integer(forKey: "vFixSpotlight") != 0
        otherLanguage = defaults.integer(forKey: "vOtherLanguage") != 0
        performLayoutCompat = defaults.integer(forKey: "vPerformLayoutCompat") != 0
        excludedApps = defaults.stringArray(forKey: "axExcludeApps") ?? []

        grayIcon = defaults.integer(forKey: "GrayIcon") != 0
        showIconOnDock = defaults.integer(forKey: "vShowIconOnDock") != 0
        showUIOnStartup = defaults.integer(forKey: "ShowUIOnStartup") != 0
        runOnStartup = SMAppService.mainApp.status == .enabled

        // Default ON: register as a login item on the very first launch only.
        if !defaults.bool(forKey: "vkLoginItemInitialized") {
            defaults.set(true, forKey: "vkLoginItemInitialized")
            if SMAppService.mainApp.status != .enabled {
                do {
                    try SMAppService.mainApp.register()
                } catch {
                    NSLog("VKey: initial login-item register failed: \(error)")
                }
            }
            runOnStartup = SMAppService.mainApp.status == .enabled
        }

        frontAppAutoSwitch = VKBridge.autoSwitchEnabledForFrontApp()

        NotificationCenter.default.addObserver(forName: .VKStateDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.reloadFromEngine()
            }
        }
        NotificationCenter.default.addObserver(forName: .vkHardwareKeyboardDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hardwareKeyboardIsJIS = VKBridge.lastHardwareKeyboardIsJIS() }
        }
        NotificationCenter.default.addObserver(forName: .vkInputSourceDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.inputSourceIsLatin = VKBridge.inputSourceIsLatin() }
        }
    }

    /// Defaults for a fresh install.
    static func registerDefaultSettings() {
        UserDefaults.standard.register(defaults: [
            "InputMethod": 1,
            "TelexStyle": 0,
            "Spelling": 1,
            "ModernOrthography": 1,
            "RestoreIfInvalidWord": 1,
            "Teencode": 1,
            "AutoSwitchByTyping": 1,
            "PauseAutoAfterManual": 1,
            "UseSmartSwitchKey": 1,
            "FixRecommendBrowser": 1,
            "vOtherLanguage": 1,
            "vUseJISLanguageKeys": isJISKeyboard ? 1 : 0,
            "vKeyboardMode": 0,
            "GrayIcon": 1,
            "SwitchKeyStatus": Int(VKEY_DEFAULT_SWITCH_STATUS),
            "vFixSpotlight": 1,
            "vUseAXReplacement": 1,
        ])
    }

    /// Engine changed state behind our back (hotkey switch, smart switch, auto switch…).
    private func reloadFromEngine() {
        suppressCallbacks = true
        if isVietnamese != (vLanguage == 1) { isVietnamese = vLanguage == 1 }
        if telexStyle != Int(vTelexStyle) { telexStyle = Int(vTelexStyle) }
        frontAppAutoSwitch = VKBridge.autoSwitchEnabledForFrontApp()
        suppressCallbacks = false
    }

    private func set(_ key: String, _ global: inout Int32, _ value: Bool) {
        guard !suppressCallbacks else { return }
        global = value ? 1 : 0
        defaults.set(value ? 1 : 0, forKey: key)
    }

    /// Reset everything to factory defaults.
    func resetToDefaults() {
        let keys = [
            "InputMethod", "TelexStyle", "InputType", "CodeTable",
            "Spelling", "ModernOrthography", "RestoreIfInvalidWord", "Teencode",
            "AutoSwitchByTyping", "PauseAutoAfterManual", "AutoSwitchPerApp", "UseSmartSwitchKey",
            "FixRecommendBrowser", "vFixSpotlight", "vUseAXReplacement",
            "vOtherLanguage", "vUseJISLanguageKeys", "vKeyboardMode", "vPerformLayoutCompat",
            "axExcludeApps", "axIncludeApps",
            "GrayIcon", "vShowIconOnDock", "ShowUIOnStartup", "SwitchKeyStatus",
        ]
        keys.forEach { defaults.removeObject(forKey: $0) }

        suppressCallbacks = true
        keyboardMode = 0
        isVietnamese = true
        telexStyle = 0
        switchKeyStatus = Int32(VKEY_DEFAULT_SWITCH_STATUS)
        autoSwitchByTyping = true
        pauseAutoAfterManual = true
        useSmartSwitchKey = true
        modernOrthography = true
        checkSpelling = true
        restoreIfWrongSpelling = true
        teencode = true
        useJISLanguageKeys = AppState.isJISKeyboard
        fixRecommendBrowser = true
        fixSpotlight = true
        otherLanguage = true
        performLayoutCompat = false
        excludedApps = []
        grayIcon = true
        showIconOnDock = false
        showUIOnStartup = false
        suppressCallbacks = false

        vLanguage = 1
        vTelexStyle = 0
        vSwitchKeyStatus = Int32(VKEY_DEFAULT_SWITCH_STATUS)
        vCheckSpelling = 1
        vUseModernOrthography = 1
        vRestoreIfWrongSpelling = 1
        vTeencode = 1
        vAutoSwitchByTyping = 1
        vPauseAutoAfterManual = 1
        vUseSmartSwitchKey = 1
        vFixRecommendBrowser = 1
        vFixSpotlight = 1
        vUseAXReplacement = 1
        vOtherLanguage = 1
        vUseJISLanguageKeys = useJISLanguageKeys ? 1 : 0
        vPerformLayoutCompat = 0
        defaults.set(0, forKey: "vKeyboardMode")

        VKBridge.reloadExcludedApps()
        VKBridge.reloadAutoSwitchSettings()
        VKBridge.setKeyboardMode(0)
        VKBridge.spellCheckingChanged()
        frontAppAutoSwitch = VKBridge.autoSwitchEnabledForFrontApp()
        recomputeCurrentAppExcluded()
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: App exclusion ("loại trừ")

    func isExcluded(_ bundleID: String) -> Bool {
        excludedApps.contains { bundleID == $0 || bundleID.hasPrefix($0) }
    }

    func updateFrontApp(bundleID: String?, name: String?) {
        frontAppBundleID = bundleID
        frontAppName = name
        recomputeCurrentAppExcluded()
        frontAppAutoSwitch = VKBridge.autoSwitchEnabledForFrontApp()
    }

    private func recomputeCurrentAppExcluded() {
        let excluded = frontAppBundleID.map { isExcluded($0) } ?? false
        if currentAppExcluded != excluded { currentAppExcluded = excluded }
    }

    func toggleExcluded(bundleID: String) {
        if excludedApps.contains(bundleID) {
            excludedApps.removeAll { $0 == bundleID }
        } else {
            excludedApps.append(bundleID)
        }
    }

    // MARK: Hotkey helpers

    static func hotkeyDescription(_ status: Int32) -> String {
        let value = UInt32(bitPattern: status)
        var parts: [String] = []
        if value & 0x100 != 0 { parts.append("⌃") }
        if value & 0x200 != 0 { parts.append("⌥") }
        if value & 0x400 != 0 { parts.append("⌘") }
        if value & 0x800 != 0 { parts.append("⇧") }
        if let name = HotkeyKeyName.name(status: status) { parts.append(name) }
        return parts.isEmpty ? "—" : parts.joined()
    }
}
