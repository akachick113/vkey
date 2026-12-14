//
//  VKBridge.h
//  VKey
//
//  Objective-C facade between the SwiftUI app and the C++ engine / event hook.
//  This header is pure Objective-C so it can be imported into Swift.
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "VKGlobals.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted (on the main queue) whenever the engine changes state behind the
/// UI's back: language switched by hotkey, smart-switch on app change, auto-switch, …
extern NSNotificationName const VKStateDidChangeNotification;

@interface VKBridge : NSObject

#pragma mark - Engine lifecycle

/// Create the event tap and initialise the engine. Returns NO when the
/// Accessibility permission is missing.
+ (BOOL)startEventTap;
+ (BOOL)stopEventTap;
+ (BOOL)isEventTapRunning;

#pragma mark - State changes driven by the UI

/// Toggle Vietnamese/English, pause auto-switch for 5s, persist and inform smart-switch.
+ (void)toggleLanguage;
+ (void)setLanguage:(int)language;
+ (BOOL)lastHardwareKeyboardIsJIS;
+ (BOOL)inputSourceIsLatin;
+ (void)setKeyboardMode:(int)mode;
+ (void)setTelexStyle:(int)style;
+ (void)spellCheckingChanged;
+ (void)reloadAutoSwitchSettings;
+ (BOOL)autoSwitchEnabledForFrontApp;
+ (void)setAutoSwitchForFrontApp:(BOOL)enabled;

/// Tell the engine a new typing session begins (space switch, …).
+ (void)requestNewSession;
/// Smart switch: the frontmost application changed.
+ (void)activeAppChanged;
/// Refresh the engine's frontmost-app / exclude state on any app activation
/// (independent of smart switch), so the hard-bypass flag stays fresh.
+ (void)frontMostAppChanged;
/// Reload the "don't touch" app list after the UI edited it (menu-bar toggle
/// or settings), re-evaluating the current app immediately.
+ (void)reloadExcludedApps;
/// Reload vSwitchKeyStatus after the UI edited it.
+ (void)persistSwitchKeyStatus;

/// Suspend/resume Vietnamese processing — used while recording hotkeys.
+ (void)setEngineSuspended:(BOOL)suspended;

#pragma mark - State changes driven by the engine (do not call from UI)

+ (void)engineDidSwitchLanguage;
+ (void)engineDidChangeLanguage:(int)language;

@end

NS_ASSUME_NONNULL_END
