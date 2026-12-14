//
//  VKBridge.mm
//  VKey
//
//  Owns the engine configuration globals, the CGEventTap lifecycle and the
//  Objective-C++ wrappers around the C++ engine APIs.
//

#import "VKBridge.h"
#include "Engine.h"

using namespace std;

NSNotificationName const VKStateDidChangeNotification = @"VKStateDidChangeNotification";

// Engine configuration globals (declared extern in Engine.h / VKGlobals.h).
// Note: vTelexStyle and vTeencode are defined inside Sources/Engine/Engine.cpp.
int vLanguage = 1;
int vCheckSpelling = 1;
int vUseModernOrthography = 1;
int vRestoreIfWrongSpelling = 1;
int vSwitchKeyStatus = VKEY_DEFAULT_SWITCH_STATUS;
int vFixRecommendBrowser = 1;
int vUseSmartSwitchKey = 1;
int vAutoSwitchByTyping = 1;
int vPauseAutoAfterManual = 1;
int vOtherLanguage = 1;
int vUseJISLanguageKeys = 0;
int vKeyboardMode = 0;
int vPerformLayoutCompat = 0;
int vFixSpotlight = 1;
int vUseAXReplacement = 1;

// Implemented in VKEngineHook.mm
extern "C" {
    void VKEngineInit(void);
    bool VKLastHardwareKeyboardIsJIS(void);
    bool VKInputSourceIsLatin(void);
    CGEventRef VKEngineCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon);
    void RequestNewSession(void);
    void OnActiveAppChanged(void);
    void VKFrontMostAppChanged(void);
    void VKReloadExcludedApps(void);
    void VKReloadAutoSwitchSettings(void);
    bool VKAutoSwitchForFrontApp(void);
    void VKSetAutoSwitchForFrontApp(bool enabled);
    void VKManualLanguageSwitchFromUI(int language);
    void OnInputMethodChanged(void);
    void OnSpellCheckingChanged(void);
    void VKSetEngineSuspended(bool suspended);
}

static CFMachPortRef      _eventTap = NULL;
static CFRunLoopSourceRef _runLoopSource = NULL;
static NSTimer*           _tapWatchdog = nil;
static BOOL               _tapRunning = NO;

extern "C" void VKReEnableEventTap(void) {
    if (_eventTap) {
        CGEventTapEnable(_eventTap, true);
        RequestNewSession();
    }
}

static NSUserDefaults* prefs(void) {
    return [NSUserDefaults standardUserDefaults];
}

static void postStateChanged(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:VKStateDidChangeNotification object:nil];
    });
}

@implementation VKBridge

#pragma mark - Engine lifecycle

+ (BOOL)startEventTap {
    if (_tapRunning)
        return YES;

    VKEngineInit();

    CGEventMask eventMask = ((1 << kCGEventKeyDown) |
                             (1 << kCGEventKeyUp) |
                             (1 << kCGEventFlagsChanged) |
                             (1 << kCGEventLeftMouseDown) |
                             (1 << kCGEventRightMouseDown) |
                             (1 << kCGEventOtherMouseDown) |
                             (1 << kCGEventLeftMouseDragged) |
                             (1 << kCGEventRightMouseDragged));

    _eventTap = CGEventTapCreate(kCGSessionEventTap,
                                 kCGHeadInsertEventTap,
                                 kCGEventTapOptionDefault,
                                 eventMask,
                                 VKEngineCallback,
                                 NULL);
    if (!_eventTap) {
        return NO;
    }

    _runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, _eventTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), _runLoopSource, kCFRunLoopCommonModes);
    CGEventTapEnable(_eventTap, true);

    // Watchdog (Vikey D1): if macOS silently disables or invalidates the tap, restore it.
    [_tapWatchdog invalidate];
    _tapWatchdog = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer* _Nonnull timer) {
        if (!_eventTap) return;
        if (!CFMachPortIsValid(_eventTap)) {
            [VKBridge stopEventTap];
            [VKBridge startEventTap];
            RequestNewSession();
            return;
        }
        if (!CGEventTapIsEnabled(_eventTap)) {
            VKReEnableEventTap();
        }
    }];
    _tapWatchdog.tolerance = 0.5;

    _tapRunning = YES;
    return YES;
}

+ (BOOL)stopEventTap {
    [_tapWatchdog invalidate];
    _tapWatchdog = nil;

    if (_tapRunning) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _runLoopSource, kCFRunLoopCommonModes);
        CFRelease(_runLoopSource);
        _runLoopSource = NULL;

        CFMachPortInvalidate(_eventTap);
        CFRelease(_eventTap);
        _eventTap = NULL;

        _tapRunning = NO;
    }
    return YES;
}

+ (BOOL)isEventTapRunning {
    return _tapRunning;
}

#pragma mark - State changes driven by the UI

+ (void)toggleLanguage {
    [self setLanguage:(vLanguage == 0 ? 1 : 0)];
}

+ (void)setLanguage:(int)language {
    VKManualLanguageSwitchFromUI(language);
    [prefs() setInteger:language forKey:@"InputMethod"];
    if (HAS_BEEP(vSwitchKeyStatus)) {
        NSBeep();
    }
    OnInputMethodChanged(); // persist for smart switch
    postStateChanged();
}

+ (BOOL)lastHardwareKeyboardIsJIS { return VKLastHardwareKeyboardIsJIS(); }
+ (BOOL)inputSourceIsLatin { return VKInputSourceIsLatin(); }

+ (void)setKeyboardMode:(int)mode {
    vKeyboardMode = mode;
    RequestNewSession();
}

+ (void)setTelexStyle:(int)style {
    vTelexStyle = style;
    [prefs() setInteger:style forKey:@"TelexStyle"];
    RequestNewSession();
    postStateChanged();
}

+ (void)spellCheckingChanged {
    OnSpellCheckingChanged();
}

+ (void)reloadAutoSwitchSettings {
    VKReloadAutoSwitchSettings();
}

+ (BOOL)autoSwitchEnabledForFrontApp {
    return VKAutoSwitchForFrontApp();
}

+ (void)setAutoSwitchForFrontApp:(BOOL)enabled {
    VKSetAutoSwitchForFrontApp(enabled);
}

+ (void)requestNewSession {
    RequestNewSession();
}

+ (void)activeAppChanged {
    OnActiveAppChanged();
}

+ (void)frontMostAppChanged {
    VKFrontMostAppChanged();
}

+ (void)reloadExcludedApps {
    VKReloadExcludedApps();
}

+ (void)persistSwitchKeyStatus {
    [prefs() setInteger:vSwitchKeyStatus forKey:@"SwitchKeyStatus"];
}

+ (void)setEngineSuspended:(BOOL)suspended {
    VKSetEngineSuspended(suspended);
}

#pragma mark - State changes driven by the engine

+ (void)engineDidSwitchLanguage {
    [prefs() setInteger:vLanguage forKey:@"InputMethod"];
    OnInputMethodChanged();
    postStateChanged();
}

+ (void)engineDidChangeLanguage:(int)language {
    vLanguage = language;
    [prefs() setInteger:language forKey:@"InputMethod"];
    postStateChanged();
}

@end
