//
//  VKeyApp.swift
//  VKey
//
//  Menu-bar Vietnamese input method for macOS, combining Vikey's auto-switch
//  engine with VKey's JIS keyboard support and SwiftUI interface.
//

import AppKit
import SwiftUI

@main
struct VKeyApp: App {
    @NSApplicationDelegateAdaptor(VKeyAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
                .environmentObject(state)
        } label: {
            MenuBarLabel()
                .environmentObject(state)
        }

        Window("VKey — Bộ gõ Tiếng Việt", id: "settings") {
            SettingsRootView()
                .environmentObject(state)
                .background(WindowAttachment(id: "settings"))
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 540, height: 580)

        Window("Chào mừng đến với VKey", id: "welcome") {
            WelcomePage()
                .environmentObject(state)
                .background(WindowAttachment(id: "welcome"))
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 480, height: 450)
    }
}

/// Lives permanently in the menu bar, so it is the one SwiftUI view that can
/// reliably receive the "open settings" request from the AppKit delegate.
struct MenuBarLabel: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: StatusIcon.image(indicator: LanguageIndicator.current(isVietnamese: state.isVietnamese, inputSourceIsLatin: state.inputSourceIsLatin), gray: state.grayIcon, excluded: state.currentAppExcluded))
            .accessibilityLabel("VKey, \(LanguageIndicator.current(isVietnamese: state.isVietnamese, inputSourceIsLatin: state.inputSourceIsLatin).menuBarText)\(state.currentAppExcluded ? ", đã tắt cho ứng dụng này" : "")")
            .onReceive(NotificationCenter.default.publisher(for: .vkOpenSettingsWindow)) { _ in
                AppWindowPresenter.shared.open("settings", using: openWindow)
            }
            .onReceive(NotificationCenter.default.publisher(for: .vkOpenWelcomeWindow)) { _ in
                AppWindowPresenter.shared.open("welcome", using: openWindow)
            }
    }
}

struct MenuContent: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var updater = UpdateChecker.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if !state.accessibilityGranted {
            Button("Cấp quyền Trợ năng…") {
                openWelcomeWindow()
            }
            Button("Kiểm tra cập nhật…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)
            Divider()
            Button("Thoát VKey") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        } else {
            Toggle("Tiếng Việt", isOn: $state.isVietnamese)
                .dynamicShortcut(state.switchKeyStatus)
                .disabled(state.currentAppExcluded)

            if !state.inputSourceIsLatin {
                Text("Đang gõ tiếng Nhật — bấm 英数 để về").disabled(true)
            }

            Toggle("Tự chuyển Anh/Việt", isOn: $state.autoSwitchByTyping)

            if let bundleID = state.frontAppBundleID {
                if !state.currentAppExcluded {
                    Toggle("Tự chuyển ở \(excludeTargetName)", isOn: Binding(
                        get: { state.frontAppAutoSwitch },
                        set: { state.setFrontAppAutoSwitch($0) }
                    ))
                }
                Toggle(isOn: Binding(
                    get: { state.currentAppExcluded },
                    set: { _ in state.toggleExcluded(bundleID: bundleID) }
                )) {
                    Text("Tắt VKey cho \(excludeTargetName)")
                }
            }

            Divider()

            Picker("Kiểu gõ", selection: $state.telexStyle) {
                ForEach(AppState.telexStyleNames.indices, id: \.self) { i in
                    Text(AppState.telexStyleNames[i]).tag(i)
                }
            }

            Picker("Bàn phím", selection: $state.keyboardMode) {
                Text("Tự động").tag(0)
                Text("JIS (Nhật)").tag(1)
                Text("Tiếng Anh (US)").tag(2)
            }

            Divider()

            Button("Cài đặt VKey…") { open(.typing) }
                .keyboardShortcut(",")
            Button("Giới thiệu VKey") { open(.about) }
            Button("Kiểm tra cập nhật…") { updater.checkForUpdates() }
                .disabled(!updater.canCheckForUpdates)

            Divider()

            Button("Thoát VKey") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    private var excludeTargetName: String {
        if let name = state.frontAppName, !name.isEmpty { return name }
        if let bid = state.frontAppBundleID {
            return bid.components(separatedBy: ".").last ?? bid
        }
        return "ứng dụng này"
    }

    private func openWelcomeWindow() {
        AppWindowPresenter.shared.open("welcome", using: openWindow)
    }

    private func open(_ page: SettingsPage) {
        state.selectedPage = page
        AppWindowPresenter.shared.open("settings", using: openWindow)
    }
}

@MainActor
final class VKeyAppDelegate: NSObject, NSApplicationDelegate {
    private var permissionTimer: Timer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppState.registerDefaultSettings()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState.shared
        NSApp.setActivationPolicy(state.showIconOnDock ? .regular : .accessory)

        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            state.updateFrontApp(bundleID: app.bundleIdentifier, name: app.localizedName)
        }

        registerWorkspaceNotifications()

        UpdateChecker.shared.start()

        NotificationCenter.default.addObserver(forName: .vkRequestAccessibility,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.askForAccessibility()
            }
        }

        if AXIsProcessTrusted() {
            startEngine()
        } else {
            state.accessibilityGranted = false
            askForAccessibility()
        }

        if state.showUIOnStartup || !state.accessibilityGranted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.openSettingsWindow()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openSettingsWindow() }
        return true
    }

    // MARK: Engine

    private func startEngine() {
        AppState.shared.accessibilityGranted = true
        if !VKBridge.startEventTap() {
            AppState.shared.accessibilityGranted = false
            askForAccessibility()
        }
    }

    private func askForAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)

        permissionTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] timer in
            if AXIsProcessTrusted() {
                timer.invalidate()
                Task { @MainActor in self?.startEngine() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    // MARK: Notifications

    private func registerWorkspaceNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(receiveWake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(receiveSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(activeAppChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func receiveWake(_ note: Notification) {
        _ = VKBridge.startEventTap()
    }

    @objc private func receiveSleep(_ note: Notification) {
        _ = VKBridge.stopEventTap()
    }

    @objc private func spaceChanged(_ note: Notification) {
        VKBridge.requestNewSession()
    }

    @objc private func activeAppChanged(_ note: Notification) {
        let tapRunning = VKBridge.isEventTapRunning()
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            AppState.shared.updateFrontApp(bundleID: app.bundleIdentifier, name: app.localizedName)
            if tapRunning { VKBridge.frontMostAppChanged() }
        }
        if vUseSmartSwitchKey != 0 && tapRunning {
            VKBridge.activeAppChanged()
        }
    }

    // MARK: Window

    private func openSettingsWindow() {
        let state = AppState.shared
        if state.accessibilityGranted {
            if let welcomeWindow = NSApp.windows.first(where: { $0.identifier?.rawValue == "welcome" }) {
                welcomeWindow.close()
            }
            NotificationCenter.default.post(name: .vkOpenSettingsWindow, object: nil)
        } else {
            if let settingsWindow = NSApp.windows.first(where: { $0.identifier?.rawValue == "settings" }) {
                settingsWindow.close()
            }
            NotificationCenter.default.post(name: .vkOpenWelcomeWindow, object: nil)
        }
    }
}

extension Notification.Name {
    static let vkHardwareKeyboardDidChange = Notification.Name("VKHardwareKeyboardDidChange")
    static let vkInputSourceDidChange = Notification.Name("VKInputSourceDidChange")
    static let vkOpenSettingsWindow = Notification.Name("VKOpenSettingsWindow")
    static let vkOpenWelcomeWindow = Notification.Name("VKOpenWelcomeWindow")
    static let vkRequestAccessibility = Notification.Name("VKRequestAccessibility")
}

extension View {
    @ViewBuilder
    func dynamicShortcut(_ status: Int32) -> some View {
        if let shortcut = ShortcutParser.parse(status) {
            self.keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
        } else {
            self
        }
    }
}

private struct ShortcutParser {
    static func parse(_ status: Int32) -> (key: KeyEquivalent, modifiers: EventModifiers)? {
        let value = UInt32(bitPattern: status)
        let char = UInt8((value >> 24) & 0xFF)
        guard char != 0xFE && char != 0 else { return nil }

        let key: KeyEquivalent
        if char == 49 || char == 32 {
            key = .space
        } else {
            let letter = String(UnicodeScalar(char)).lowercased()
            if let c = letter.first {
                key = KeyEquivalent(c)
            } else {
                key = KeyEquivalent(" ")
            }
        }

        var modifiers: EventModifiers = []
        if value & 0x100 != 0 { _ = modifiers.insert(.control) }
        if value & 0x200 != 0 { _ = modifiers.insert(.option) }
        if value & 0x400 != 0 { _ = modifiers.insert(.command) }
        if value & 0x800 != 0 { _ = modifiers.insert(.shift) }

        return (key, modifiers)
    }
}
