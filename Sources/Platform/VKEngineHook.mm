//
//  VKEngineHook.mm
//  VKey
//
//  CGEventTap hook + key synthesis. Combines Vikey's auto-switch and typing fixes
//  with VKey's JIS keyboard support, Spotlight/Raycast/Alfred AX replacement, and
//  lock-free hot-path caching.
//  Based on OpenKey by Tuyen Mai and Vikey by Tony Dinh (GPL-3.0).
//
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <Foundation/Foundation.h>
#include <libproc.h>
#include <atomic>
#include "Engine.h"
#include "VKKeyLayout.h"
#import "VKBridge.h"

using namespace std;

// Marks keystrokes VKey posts itself, so the callback can skip them cheaply.
#define VKEY_EVENT_TAG 0x0F341991

static std::atomic<bool> _lastHardwareKeyboardIsJIS{false};
static std::atomic<bool> _hasHardwareKeyboardEvent{false};
extern "C" bool VKLastHardwareKeyboardIsJIS(void) {
    if (!_hasHardwareKeyboardEvent.load()) return KBGetLayoutType((SInt16)LMGetKbdType()) == kKeyboardJIS;
    return _lastHardwareKeyboardIsJIS.load();
}

#define MODIFIER_FLAGS (kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand | kCGEventFlagMaskShift)
#define PLAIN_ARROW ((_keycode == KEY_LEFT || _keycode == KEY_RIGHT) && \
                     !(_flag & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate | kCGEventFlagMaskShift)))
#define OTHER_CONTROL_KEY ((_flag & kCGEventFlagMaskCommand) || (_flag & kCGEventFlagMaskControl) || \
                           (_flag & kCGEventFlagMaskAlternate) || (_flag & kCGEventFlagMaskSecondaryFn) || \
                           (_flag & kCGEventFlagMaskNumericPad) || (_flag & kCGEventFlagMaskHelp))

#define MAX_UNICODE_STRING  20
#define EMPTY_HOTKEY 0xFE0000FE
#define LOAD_DATA(VAR, KEY) VAR = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@#KEY]

extern "C" void VKReEnableEventTap(void); // implemented in VKBridge.mm

// Set by VKBridge while VKey's own UI (e.g. HotkeyEditor) needs raw keys.
bool _vkEngineSuspended = false;
extern "C" void VKSetEngineSuspended(bool suspended) { _vkEngineSuspended = suspended; }

extern "C" {
    // App which must receive U+200C instead of U+202F as empty character.
    NSArray* _niceSpaceApp = @[@"com.sublimetext.3",
                               @"com.sublimetext.2"];

    // Design apps whose text engine draws U+202F/U+200C as a missing-glyph box.
    NSArray* _autocompleteFixSkipApp = @[@"com.adobe.",
                                         @"com.seriflabs."];

    // Overlay search fields that process input asynchronously: edit atomically via AX.
    NSArray* _slowPathApp = @[@"com.apple.Spotlight",
                              @"com.apple.campo",              // new Spotlight on macOS 26/27 (Tahoe)
                              @"com.apple.launchpad.launcher",
                              @"com.raycast.macos",
                              @"com.runningwithcrayons.Alfred"];

    AXUIElementRef _axSystemWide = NULL;
    AXUIElementRef _axCachedFocused = NULL;
    NSArray* _excludedApps = @[];
    bool _axCachedIsSlow = false;
    CFAbsoluteTime _axCacheTime = 0;
    pid_t _axLoggedPid = 0;
    CFAbsoluteTime _lastKeystrokeTime = 0;
    bool _cachedIsEnglishLayout = true;
    bool _inputSourceObserverInstalled = false;
    pid_t _frontMostPid = 0;
    NSString* _frontMostApp = @"UnknownApp";
    bool _frontMostSkipsAutocompleteFix = false;
    bool _frontMostIsExcluded = false;

    // Performance caches
    CGKeyCode _compatKeyCodeCache[128];
    NSMutableDictionary<NSNumber*, NSString*>* _pidBundleIdCache = nil;

    // Auto-switch settings cache (never hit NSUserDefaults on the hot key path).
    static int _autoSwitchGlobal = 1;
    static bool _pauseAfterManualEnabled = true;
    static NSDictionary<NSString*, NSNumber*>* _autoSwitchPerApp = @{};
    static bool _frontMostAutoSwitch = true;
    static CFAbsoluteTime _autoPauseUntil = 0;

    static int AutoSwitchForApp(NSString* app) {
        if (app.length > 0) {
            NSNumber* own = _autoSwitchPerApp[app];
            if (own != nil) return [own intValue] ? 1 : 0;
        }
        return _autoSwitchGlobal;
    }

    static bool AutoSwitchPaused() {
        return CFAbsoluteTimeGetCurrent() < _autoPauseUntil;
    }

    // ---- Auto switch by typing state --------------------------------------------------------
    static Uint32 _enKeys[MAX_BUFF];
    static int _enCount = 0;
    static bool _enValid = true;
    static bool _enAfterShortcut = false;
    static bool _enAfterDouble = false;
    static bool _viBypassWord = false;
    static Uint32 _viPrevRestoredKeys[MAX_BUFF];
    static int _viPrevRestoredCount = 0;

    struct AutoFixUndo {
        bool active;
        bool breakGone;
        int removeCount;
        UniChar text[MAX_BUFF + 1];
        int textCount;
        int language;
        Uint32 keys[MAX_BUFF];
        int keyCount;
    };
    static Uint32 _undoneKeys[MAX_BUFF];
    static int _undoneCount = 0;
    static AutoFixUndo _autoFixUndo = {};

    // Look-back history (up to 2 previous words in English mode)
    static Uint32 _enPrevKeys[2][MAX_BUFF];
    static int _enPrevCounts[2];
    static int _enPrevN = 0;
    static bool _enPrevRestored = false;

    // ← then → round trip inside a word (D51)
    static Uint32 _enNavKeys[MAX_BUFF];
    static int _enNavCount = 0, _enNavPrevN = 0, _enNavOffset = 0;
    static bool _enNavValid = true, _enNavAfterDouble = false;

    static void StartEnglishWord(bool valid) {
        _enCount = 0;
        _enValid = valid;
        _enAfterShortcut = false;
    }

    static void ResetEnglishWord(bool valid) {
        _enAfterDouble = false;
        _viBypassWord = false;
        _viPrevRestoredCount = 0;
        _undoneCount = 0;
        StartEnglishWord(valid);
        _enPrevN = 0;
        _enNavOffset = 0;
        vAutoSwitchForget();
    }

    static void PauseAutoSwitchAfterManual() {
        if (!_pauseAfterManualEnabled) return;
        _autoPauseUntil = CFAbsoluteTimeGetCurrent() + 5.0;
        vAutoSwitchByTyping = 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (AutoSwitchPaused()) return;
            vAutoSwitchByTyping = _frontMostAutoSwitch ? 1 : 0;
            StartEnglishWord(false);
        });
    }

    void VKReloadAutoSwitchSettings(void) {
        NSUserDefaults* d = [NSUserDefaults standardUserDefaults];
        id on = [d objectForKey:@"AutoSwitchByTyping"];
        _autoSwitchGlobal = (on == nil) ? 1 : ([on intValue] ? 1 : 0);
        id pause = [d objectForKey:@"PauseAutoAfterManual"];
        _pauseAfterManualEnabled = (pause == nil) ? true : ([pause intValue] != 0);
        vPauseAutoAfterManual = _pauseAfterManualEnabled ? 1 : 0;
        NSDictionary* perApp = [d dictionaryForKey:@"AutoSwitchPerApp"];
        _autoSwitchPerApp = perApp ? [perApp copy] : @{};
        _frontMostAutoSwitch = AutoSwitchForApp(_frontMostApp) != 0;
        if (!AutoSwitchPaused()) {
            vAutoSwitchByTyping = _frontMostAutoSwitch ? 1 : 0;
        }
    }

    bool VKAutoSwitchForFrontApp(void) {
        return AutoSwitchForApp(_frontMostApp) != 0;
    }

    void VKSetAutoSwitchForFrontApp(bool enabled) {
        NSString* app = _frontMostApp;
        if (app.length == 0) return;
        NSUserDefaults* d = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary* m = [[d dictionaryForKey:@"AutoSwitchPerApp"] mutableCopy] ?: [NSMutableDictionary dictionary];
        int val = enabled ? 1 : 0;
        if (val == _autoSwitchGlobal) {
            [m removeObjectForKey:app];
        } else {
            m[app] = @(val);
        }
        [d setObject:m forKey:@"AutoSwitchPerApp"];
        _autoSwitchPerApp = [m copy];
        _frontMostAutoSwitch = val != 0;
        if (!AutoSwitchPaused()) {
            vAutoSwitchByTyping = _frontMostAutoSwitch ? 1 : 0;
        }
        StartEnglishWord(false);
    }

    void VKManualLanguageSwitchFromUI(int language) {
        PauseAutoSwitchAfterManual();
        _autoFixUndo.active = false;
        ResetEnglishWord(true);
        vLanguage = language ? 1 : 0;
        startNewSession();
    }

    NSString* VKGetBundleIdentifierForPid(pid_t pid) {
        if (pid <= 0) return nil;
        if (_pidBundleIdCache == nil) {
            _pidBundleIdCache = [[NSMutableDictionary alloc] init];
        }
        NSNumber* key = @(pid);
        NSString* cached = _pidBundleIdCache[key];
        if (cached != nil) {
            return [cached isEqualToString:@"__nil__"] ? nil : cached;
        }
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        NSString* bid = app.bundleIdentifier;
        if (bid == nil) {
            bid = app.localizedName;
        }
        if (bid != nil) {
            _pidBundleIdCache[key] = bid;
        } else {
            _pidBundleIdCache[key] = @"__nil__";
        }
        if (_pidBundleIdCache.count > 100) {
            [_pidBundleIdCache removeAllObjects];
        }
        return bid;
    }

    void VKUpdateInputSourceCache() {
        TISInputSourceRef isource = TISCopyCurrentKeyboardInputSource();
        if (isource != NULL) {
            CFArrayRef languages = (CFArrayRef)TISGetInputSourceProperty(isource, kTISPropertyInputSourceLanguages);
            if (languages != NULL && CFArrayGetCount(languages) > 0) {
                CFStringRef langRef = (CFStringRef)CFArrayGetValueAtIndex(languages, 0);
                if (langRef != NULL) {
                    NSString *currentLanguage = (__bridge NSString *)langRef;
                    _cachedIsEnglishLayout = [currentLanguage isLike:@"en"];
                }
            }
            CFRelease(isource);
        }
        for (int i = 0; i < 128; i++) {
            _compatKeyCodeCache[i] = 0xFFFF;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"VKInputSourceDidChange" object:nil];
        });
    }

    bool VKInputSourceIsLatin(void) { return _cachedIsEnglishLayout; }

    void VKInputSourceChangedCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
        VKUpdateInputSourceCache();
    }

    void AXInvalidateFocusCache() {
        if (_axCachedFocused) { CFRelease(_axCachedFocused); _axCachedFocused = NULL; }
        _axCachedIsSlow = false;
        _axCacheTime = 0;
    }

    bool AXAppIsExcluded(NSString* bid) {
        if (bid == nil)
            return false;
        for (NSString* excluded in _excludedApps) {
            if ([bid isEqualToString:excluded] || [bid hasPrefix:excluded]) {
                return true;
            }
        }
        return false;
    }

    void VKReloadExcludedApps() {
        NSArray* apps = [[NSUserDefaults standardUserDefaults] stringArrayForKey:@"axExcludeApps"];
        _excludedApps = apps != nil ? [apps copy] : @[];
        _frontMostIsExcluded = AXAppIsExcluded(_frontMostApp);
    }

    void AXRefreshFocusCache() {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (_axCacheTime != 0 && ((now - _axCacheTime) < 2.0 || (now - _lastKeystrokeTime) < 0.5))
            return;
        AXInvalidateFocusCache();
        _axCacheTime = now;
        if (_axSystemWide == NULL)
            _axSystemWide = AXUIElementCreateSystemWide();
        AXUIElementRef focused = NULL;
        if (AXUIElementCopyAttributeValue(_axSystemWide, kAXFocusedUIElementAttribute, (CFTypeRef*)&focused) != kAXErrorSuccess || focused == NULL)
            return;
        _axCachedFocused = focused;
        pid_t pid = 0;
        if (AXUIElementGetPid(focused, &pid) == kAXErrorSuccess) {
            NSString* bid = nil;
            if (pid == _frontMostPid && _frontMostApp != nil) {
                bid = _frontMostApp;
            } else {
                bid = VKGetBundleIdentifierForPid(pid);
            }

            NSString* exePath = nil;
            char pathbuf[PROC_PIDPATHINFO_MAXSIZE];
            if (proc_pidpath(pid, pathbuf, sizeof(pathbuf)) > 0) {
                exePath = [NSString stringWithUTF8String:pathbuf];
            }

            bool slow = (bid != nil) && [_slowPathApp containsObject:bid];
            if (!slow && exePath != nil) {
                slow = [exePath containsString:@"/Spotlight.app/"] ||
                       [exePath containsString:@"/Campo.app/"];
            }
            _axCachedIsSlow = slow;

            if (slow && _axLoggedPid != pid) {
                NSLog(@"VKey: Accessibility edit path active for pid %d", pid);
                _axLoggedPid = pid;
            }
        }
    }

    bool AXSlowPathActive() {
        AXRefreshFocusCache();
        if (!vUseAXReplacement || !vFixSpotlight)
            return false;
        return _axCachedIsSlow;
    }

    CGEventSourceRef myEventSource = NULL;
    vKeyHookState* pData;
    CGEventRef eventBackSpaceDown;
    CGEventRef eventBackSpaceUp;
    CGKeyCode _keycode;
    CGKeyCode _physicalKeycode;
    UniChar _currentEventCharacter = 0;
    bool _hardwareKeyboardIsJIS = false;
    bool _currentKeyboardIsJIS = false;
    bool _jisLogicalShift = false;
    int64_t _lastKeyboardType = -1;
    CGEventFlags _flag, _lastFlag = 0;
    static bool _modifierChordUsed = false;
    CGEventTapProxy _proxy;

    bool _hasJustUsedHotKey = false;
    int _languageTemp = 0;
    vector<Byte> savedSmartSwitchKeyData;

    static bool IsLetterKey(const Uint16& key) {
        switch (key) {
            case KEY_A: case KEY_B: case KEY_C: case KEY_D: case KEY_E: case KEY_F: case KEY_G: case KEY_H: case KEY_I:
            case KEY_J: case KEY_K: case KEY_L: case KEY_M: case KEY_N: case KEY_O: case KEY_P: case KEY_Q: case KEY_R:
            case KEY_S: case KEY_T: case KEY_U: case KEY_V: case KEY_W: case KEY_X: case KEY_Y: case KEY_Z:
                return true;
            default:
                return false;
        }
    }

    static bool IsWhitespaceKey(const Uint16& key) {
        return key == KEY_SPACE || key == KEY_RETURN || key == KEY_ENTER || key == KEY_TAB;
    }

    static bool IsWordStartKey(const Uint16& key, bool shift) {
        return IsWhitespaceKey(key) || (key == KEY_9 && shift) || key == KEY_LEFT_BRACKET || key == KEY_QUOTE;
    }

    static UniChar CharacterOf(const Uint32& data) {
        if (data & (CHAR_CODE_MASK | PURE_CHARACTER_MASK)) return (UniChar)(data & 0xFFFF);
        return (UniChar)keyCodeToCharacter(data);
    }

    bool AXReplaceTextDirect(long deleteCount, NSString* insert) {
        AXUIElementRef focused = _axCachedFocused;
        if (focused == NULL)
            return false;

        AXValueRef rangeVal = NULL;
        AXError err = AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute, (CFTypeRef*)&rangeVal);
        if (err != kAXErrorSuccess || rangeVal == NULL) {
            AXInvalidateFocusCache();
            return false;
        }
        CFRange sel = CFRangeMake(0, 0);
        bool gotRange = AXValueGetValue(rangeVal, (AXValueType)kAXValueCFRangeType, &sel);
        CFRelease(rangeVal);
        if (!gotRange || sel.location < deleteCount) {
            return false;
        }
        CFRange replaceRange = CFRangeMake(sel.location - deleteCount, deleteCount + sel.length);

        AXValueRef newRangeVal = AXValueCreate((AXValueType)kAXValueCFRangeType, &replaceRange);
        err = AXUIElementSetAttributeValue(focused, kAXSelectedTextRangeAttribute, newRangeVal);
        CFRelease(newRangeVal);
        if (err == kAXErrorSuccess) {
            err = AXUIElementSetAttributeValue(focused, kAXSelectedTextAttribute, (__bridge CFTypeRef)insert);
            if (err == kAXErrorSuccess)
                return true;
        }

        CFTypeRef valueRef = NULL;
        err = AXUIElementCopyAttributeValue(focused, kAXValueAttribute, &valueRef);
        if (err != kAXErrorSuccess || valueRef == NULL) {
            AXInvalidateFocusCache();
            return false;
        }
        if (CFGetTypeID(valueRef) != CFStringGetTypeID()) {
            CFRelease(valueRef);
            return false;
        }
        NSString* value = (__bridge_transfer NSString*)valueRef;
        if ((NSUInteger)(replaceRange.location + replaceRange.length) > value.length) {
            return false;
        }
        NSString* newValue = [value stringByReplacingCharactersInRange:NSMakeRange(replaceRange.location, replaceRange.length)
                                                            withString:insert];
        err = AXUIElementSetAttributeValue(focused, kAXValueAttribute, (__bridge CFTypeRef)newValue);
        if (err != kAXErrorSuccess) {
            AXInvalidateFocusCache();
            return false;
        }
        CFRange caret = CFRangeMake(replaceRange.location + (long)insert.length, 0);
        AXValueRef caretVal = AXValueCreate((AXValueType)kAXValueCFRangeType, &caret);
        AXUIElementSetAttributeValue(focused, kAXSelectedTextRangeAttribute, caretVal);
        CFRelease(caretVal);
        return true;
    }

    bool TryAXProcessKey() {
        Uint16 buf[MAX_BUFF * 2];
        int n = 0;
        for (int k = pData->newCharCount - 1; k >= 0; k--) {
            Uint32 t = pData->charData[k];
            Uint16 ch = CharacterOf(t);
            if (ch == 0) return false;
            buf[n++] = ch;
        }
        if (pData->code == vRestore || pData->code == vRestoreAndStartNewSession) {
            bool isCaps = VKShouldTreatAsCapsForCharacter(_currentKeyboardIsJIS, _jisLogicalShift,
                (_flag & kCGEventFlagMaskShift) != 0, (_flag & kCGEventFlagMaskAlphaShift) != 0, IsLetterKey(_keycode));
            Uint16 keyChar = VKCurrentKeyCharacter(_currentKeyboardIsJIS, _keycode, isCaps,
                                                   _currentKeyboardIsJIS ? _currentEventCharacter : 0);
            if (keyChar == 0)
                return false;
            buf[n++] = keyChar;
        }
        NSString* replacement = [NSString stringWithCharacters:buf length:n];
        if (!AXReplaceTextDirect(pData->backspaceCount, replacement))
            return false;
        if (pData->code == vRestoreAndStartNewSession)
            startNewSession();
        return true;
    }

    void VKEngineInit() {
        NSUserDefaults* prefs = [NSUserDefaults standardUserDefaults];
        auto get = ^int(NSString* key, int fallback) {
            id v = [prefs objectForKey:key];
            return v == nil ? fallback : [v intValue];
        };

        vLanguage = get(@"InputMethod", 1) ? 1 : 0;
        if ([prefs objectForKey:@"TelexStyle"] != nil) {
            vTelexStyle = (int)[prefs integerForKey:@"TelexStyle"];
        } else if ([prefs objectForKey:@"InputType"] != nil) {
            int legacy = (int)[prefs integerForKey:@"InputType"];
            vTelexStyle = (legacy == 2) ? 1 : (legacy == 3 ? 2 : 0);
        } else {
            vTelexStyle = 0;
        }
        vCheckSpelling = get(@"Spelling", 1);
        vUseModernOrthography = get(@"ModernOrthography", 1);
        vRestoreIfWrongSpelling = get(@"RestoreIfInvalidWord", 1);
        vTeencode = get(@"Teencode", 1);
        vFixRecommendBrowser = get(@"FixRecommendBrowser", 1);
        vUseSmartSwitchKey = get(@"UseSmartSwitchKey", 1);
        vOtherLanguage = get(@"vOtherLanguage", 1);
        vUseJISLanguageKeys = get(@"vUseJISLanguageKeys", 0);
        vKeyboardMode = get(@"vKeyboardMode", 0);
        vPerformLayoutCompat = get(@"vPerformLayoutCompat", 0);
        vFixSpotlight = get(@"vFixSpotlight", 1);
        vUseAXReplacement = get(@"vUseAXReplacement", 1);

        VKReloadExcludedApps();
        VKReloadAutoSwitchSettings();

        LOAD_DATA(vSwitchKeyStatus, SwitchKeyStatus);
        if (vSwitchKeyStatus == 0)
            vSwitchKeyStatus = VKEY_DEFAULT_SWITCH_STATUS;

        if (myEventSource == NULL) {
            myEventSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
            eventBackSpaceDown = CGEventCreateKeyboardEvent(myEventSource, 51, true);
            CGEventSetIntegerValueField(eventBackSpaceDown, kCGEventSourceUserData, VKEY_EVENT_TAG);
            eventBackSpaceUp = CGEventCreateKeyboardEvent(myEventSource, 51, false);
            CGEventSetIntegerValueField(eventBackSpaceUp, kCGEventSourceUserData, VKEY_EVENT_TAG);
        }
        pData = (vKeyHookState*)vKeyInit();
        vSetCheckSpelling();

        NSData *data = [prefs objectForKey:@"smartSwitchKey"];
        initSmartSwitchKey((Byte*)data.bytes, (int)data.length);

        VKUpdateInputSourceCache();

        if (!_inputSourceObserverInstalled) {
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDistributedCenter(),
                NULL,
                VKInputSourceChangedCallback,
                kTISNotifySelectedKeyboardInputSourceChanged,
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );
            _inputSourceObserverInstalled = true;
        }
    }

    void RequestNewSession() {
        AXInvalidateFocusCache();
        _autoFixUndo.active = false;
        ResetEnglishWord(true);
        vKeyHandleEvent(vKeyEvent::Mouse, vKeyEventState::MouseDown, 0);
    }

    void updateFrontMostAppFlags() {
        _frontMostSkipsAutocompleteFix = false;
        for (NSString* prefix in _autocompleteFixSkipApp) {
            if ([_frontMostApp hasPrefix:prefix]) {
                _frontMostSkipsAutocompleteFix = true;
                break;
            }
        }
        _frontMostIsExcluded = AXAppIsExcluded(_frontMostApp);
        _frontMostAutoSwitch = AutoSwitchForApp(_frontMostApp) != 0;
        if (!AutoSwitchPaused()) {
            vAutoSwitchByTyping = _frontMostAutoSwitch ? 1 : 0;
        }
    }

    void queryFrontMostApp() {
        NSRunningApplication* app = [[NSWorkspace sharedWorkspace] frontmostApplication];
        NSString* bundleIdentifier = app.bundleIdentifier;
        if (bundleIdentifier == nil || [bundleIdentifier compare:[[NSBundle mainBundle] bundleIdentifier]] != 0) {
            _frontMostApp = bundleIdentifier;
            if (_frontMostApp == nil)
                _frontMostApp = app.localizedName != nil ? app.localizedName : @"UnknownApp";
            _frontMostPid = app.processIdentifier;
            updateFrontMostAppFlags();
        }
    }

    void updateFrontMostAppForEvent(CGEventRef event) {
        pid_t pid = (pid_t)CGEventGetIntegerValueField(event, kCGEventTargetUnixProcessID);
        if (pid <= 0 || pid == _frontMostPid)
            return;
        NSString* bundleIdentifier = VKGetBundleIdentifierForPid(pid);
        if (bundleIdentifier == nil || [bundleIdentifier compare:[[NSBundle mainBundle] bundleIdentifier]] != 0) {
            _frontMostApp = bundleIdentifier ? bundleIdentifier : @"UnknownApp";
            _frontMostPid = pid;
            updateFrontMostAppFlags();
        }
    }

    void VKFrontMostAppChanged() {
        queryFrontMostApp();
    }

    static bool _smartSwitchSavePending = false;
    void saveSmartSwitchKeyData() {
        if (_smartSwitchSavePending) return;
        _smartSwitchSavePending = true;
        dispatch_async(dispatch_get_main_queue(), ^{
            _smartSwitchSavePending = false;
            getSmartSwitchKeySaveData(savedSmartSwitchKeyData);
            NSData* _data = [NSData dataWithBytes:savedSmartSwitchKeyData.data() length:savedSmartSwitchKeyData.size()];
            [[NSUserDefaults standardUserDefaults] setObject:_data forKey:@"smartSwitchKey"];
        });
    }

    void OnActiveAppChanged() {
        AXInvalidateFocusCache();
        VKUpdateInputSourceCache();
        queryFrontMostApp();
        ResetEnglishWord(true);
        _autoFixUndo.active = false;
        if (_frontMostIsExcluded) return;
        _languageTemp = getAppInputMethodStatus(string(_frontMostApp.UTF8String), vLanguage);
        if ((_languageTemp & 0x01) != vLanguage) {
            if (_languageTemp != -1) {
                vLanguage = _languageTemp & 0x01;
                [VKBridge engineDidChangeLanguage:vLanguage];
                startNewSession();
            } else {
                saveSmartSwitchKeyData();
            }
        }
    }

    void OnInputMethodChanged() {
        if (vUseSmartSwitchKey) {
            queryFrontMostApp();
            if (_frontMostIsExcluded) return;
            setAppInputMethodStatus(string(_frontMostApp.UTF8String), vLanguage);
            saveSmartSwitchKeyData();
        }
    }

    void OnSpellCheckingChanged() {
        vSetCheckSpelling();
    }

    static void PostText(const UniChar* text, int count) {
        for (int start = 0; start < count; start += 16) {
            int n = MIN(16, count - start);
            CGEventRef down = CGEventCreateKeyboardEvent(myEventSource, 0, true);
            CGEventRef up = CGEventCreateKeyboardEvent(myEventSource, 0, false);
            CGEventSetIntegerValueField(down, kCGEventSourceUserData, VKEY_EVENT_TAG);
            CGEventSetIntegerValueField(up, kCGEventSourceUserData, VKEY_EVENT_TAG);
            CGEventKeyboardSetUnicodeString(down, n, text + start);
            CGEventKeyboardSetUnicodeString(up, n, text + start);
            CGEventTapPostEvent(_proxy, down);
            CGEventTapPostEvent(_proxy, up);
            CFRelease(down);
            CFRelease(up);
        }
    }

    void SendKeyCode(CGKeyCode key, CGEventFlags flags) {
        CGEventRef down = CGEventCreateKeyboardEvent(myEventSource, key, true);
        CGEventRef up = CGEventCreateKeyboardEvent(myEventSource, key, false);
        CGEventSetIntegerValueField(down, kCGEventSourceUserData, VKEY_EVENT_TAG);
        CGEventSetIntegerValueField(up, kCGEventSourceUserData, VKEY_EVENT_TAG);
        flags |= kCGEventFlagMaskNonCoalesced;
        CGEventSetFlags(down, flags);
        CGEventSetFlags(up, flags);
        CGEventTapPostEvent(_proxy, down);
        CGEventTapPostEvent(_proxy, up);
        CFRelease(down);
        CFRelease(up);
    }

    void SendEmptyCharacter() {
        UniChar c = [_niceSpaceApp containsObject:_frontMostApp] ? 0x200C : 0x202F;
        PostText(&c, 1);
    }

    void SendBackspace() {
        CGEventTapPostEvent(_proxy, eventBackSpaceDown);
        CGEventTapPostEvent(_proxy, eventBackSpaceUp);
    }

    void SendNewCharString() {
        UniChar text[MAX_BUFF + 2];
        int n = 0;
        for (int k = pData->newCharCount - 1; k >= 0 && n < MAX_BUFF; k--) {
            Uint32 c = pData->charData[k];
            text[n++] = CharacterOf(c);
        }
        bool sendControlKey = false;
        if (pData->code == vRestore || pData->code == vRestoreAndStartNewSession) {
            bool isCaps = VKShouldTreatAsCapsForCharacter(_currentKeyboardIsJIS, _jisLogicalShift,
                (_flag & kCGEventFlagMaskShift) != 0, (_flag & kCGEventFlagMaskAlphaShift) != 0, IsLetterKey(_keycode));
            Uint16 ch = VKCurrentKeyCharacter(_currentKeyboardIsJIS, _keycode, isCaps,
                                              _currentKeyboardIsJIS ? _currentEventCharacter : 0);
            if (ch != 0) text[n++] = ch;
            else sendControlKey = true;
        }
        if (pData->code == vRestoreAndStartNewSession) startNewSession();
        if (n > 0) PostText(text, n);
        if (sendControlKey) SendKeyCode(_currentKeyboardIsJIS ? _physicalKeycode : _keycode, _flag);
    }

    void SendEngineOutput() {
        if (AXSlowPathActive() && TryAXProcessKey()) {
            return;
        }

        if (vFixRecommendBrowser && !_frontMostSkipsAutocompleteFix && pData->extCode != 4 && pData->backspaceCount < MAX_BUFF - 1) {
            SendEmptyCharacter();
            pData->backspaceCount++;
        }

        if (pData->backspaceCount > 0 && pData->backspaceCount < MAX_BUFF) {
            for (int i = 0; i < pData->backspaceCount; i++) {
                SendBackspace();
            }
        }

        SendNewCharString();
    }

    CGKeyCode HotkeyKeycode() {
        return _currentKeyboardIsJIS ? _physicalKeycode : _keycode;
    }

    bool checkHotKey(int hotKeyData, CGEventFlags flags, bool checkKeyCode=true) {
        if ((hotKeyData & (~0x8000)) == EMPTY_HOTKEY)
            return false;
        if (HAS_CONTROL(hotKeyData) ^ GET_BOOL(flags & kCGEventFlagMaskControl))
            return false;
        if (HAS_OPTION(hotKeyData) ^ GET_BOOL(flags & kCGEventFlagMaskAlternate))
            return false;
        if (HAS_COMMAND(hotKeyData) ^ GET_BOOL(flags & kCGEventFlagMaskCommand))
            return false;
        if (HAS_SHIFT(hotKeyData) ^ GET_BOOL(flags & kCGEventFlagMaskShift))
            return false;
        if (checkKeyCode) {
            if (GET_SWITCH_KEY(hotKeyData) != HotkeyKeycode())
                return false;
        }
        return true;
    }

    void switchLanguage() {
        PauseAutoSwitchAfterManual();
        _autoFixUndo.active = false;
        ResetEnglishWord(true);
        if (vLanguage == 0)
            vLanguage = 1;
        else
            vLanguage = 0;
        if (HAS_BEEP(vSwitchKeyStatus))
            NSBeep();
        [VKBridge engineDidSwitchLanguage];
        startNewSession();
    }

    // ---- Auto switch helpers ---------------------------------------------------------------

    static void RememberAutoFix(int correctedCount) {
        _autoFixUndo.active = false;
        if (vAutoSwitchUndoCount <= 0 || correctedCount <= 0) return;
        for (int x = 0; x < vAutoSwitchUndoCount; x++) {
            if ((vAutoSwitchUndoData[x] & 0xFFFF) == KEY_SPACE && !(vAutoSwitchUndoData[x] & CHAR_CODE_MASK)) return;
        }
        bool isCaps = VKShouldTreatAsCapsForCharacter(_currentKeyboardIsJIS, _jisLogicalShift,
            (_flag & kCGEventFlagMaskShift) != 0, (_flag & kCGEventFlagMaskAlphaShift) != 0, IsLetterKey(_keycode));
        Uint16 breakChar = VKCurrentKeyCharacter(_currentKeyboardIsJIS, _keycode, isCaps,
                                                 _currentKeyboardIsJIS ? _currentEventCharacter : 0);
        if (breakChar == 0) return;

        int n = 0;
        for (int x = 0; x < vAutoSwitchUndoCount && n < MAX_BUFF; x++) {
            UniChar c = CharacterOf(vAutoSwitchUndoData[x]);
            if (c == 0) return;
            _autoFixUndo.text[n++] = c;
        }
        _autoFixUndo.textCount = n;
        _autoFixUndo.keyCount = 0;
        for (int x = 0; x < vAutoSwitchUndoCount && x < MAX_BUFF; x++) {
            if (vAutoSwitchUndoData[x] & CHAR_CODE_MASK) { _autoFixUndo.keyCount = 0; break; }
            _autoFixUndo.keys[_autoFixUndo.keyCount++] = vAutoSwitchUndoData[x];
        }
        _autoFixUndo.removeCount = correctedCount + 1;
        _autoFixUndo.language = vLanguage;
        _autoFixUndo.breakGone = false;
        _autoFixUndo.active = true;
    }

    static bool UndoAutoFixWithBackspace() {
        if (!_autoFixUndo.active) return false;
        _autoFixUndo.active = false;

        NSString* undoStr = [NSString stringWithCharacters:_autoFixUndo.text length:_autoFixUndo.textCount];
        if (!(AXSlowPathActive() && AXReplaceTextDirect(_autoFixUndo.removeCount, undoStr))) {
            int removeCount = _autoFixUndo.removeCount;
            if (vFixRecommendBrowser && !_frontMostSkipsAutocompleteFix) {
                SendEmptyCharacter();
                removeCount++;
            }
            for (int x = 0; x < removeCount; x++) {
                SendBackspace();
            }
            PostText(_autoFixUndo.text, _autoFixUndo.textCount);
        }

        if (vLanguage != _autoFixUndo.language) {
            vLanguage = _autoFixUndo.language;
            if (VKShouldPersistSmartSwitch(false)) {
                [VKBridge engineDidSwitchLanguage];
            } else {
                [VKBridge engineDidChangeLanguage:vLanguage];
            }
        }
        startNewSession();
        ResetEnglishWord(false);
        if (vLanguage == 0 && _autoFixUndo.keyCount > 0) {
            memcpy(_enKeys, _autoFixUndo.keys, _autoFixUndo.keyCount * sizeof(Uint32));
            _enCount = _autoFixUndo.keyCount;
            _enValid = true;
            memcpy(_undoneKeys, _autoFixUndo.keys, _autoFixUndo.keyCount * sizeof(Uint32));
            _undoneCount = _autoFixUndo.keyCount;
        }
        return true;
    }

    static void AutoSwitchTo(int language) {
        if (vLanguage == language) return;
        _viPrevRestoredCount = 0;
        vLanguage = language;
        if (VKShouldPersistSmartSwitch(false)) {
            [VKBridge engineDidSwitchLanguage];
        } else {
            [VKBridge engineDidChangeLanguage:language];
        }
        startNewSession();
        vAutoSwitchForget();
    }

    static void ApplyAutoSwitchToEnglish(int correctedCount, bool atWordBreak) {
        vAutoSwitchRequest = -1;
        const auto action = VKViAutoSwitchActionFor(atWordBreak);
        if (action == VKViAutoSwitchKeepVietnamese) {
            RememberAutoFix(correctedCount);
            startNewSession();
            vAutoSwitchForget();
            _viBypassWord = false;
            if (_keycode == KEY_SPACE && vAutoSwitchRestoredCount > 0 && vAutoSwitchRestoredCount < MAX_BUFF) {
                memcpy(_viPrevRestoredKeys, vAutoSwitchRestoredKeys, vAutoSwitchRestoredCount * sizeof(Uint32));
                _viPrevRestoredCount = vAutoSwitchRestoredCount;
            } else {
                _viPrevRestoredCount = 0;
            }
        } else {
            _autoFixUndo.active = false;
            startNewSession();
            vAutoSwitchForget();
            _viBypassWord = true;
            _viPrevRestoredCount = 0;
            _enCount = 0;
            _enValid = false;
            _enPrevN = 0;
            _enAfterDouble = true;
        }
    }

    // 0 = fall through to normal Vietnamese handling, 1 = pass raw event through, 2 = replaced & consumed (NULL).
    static int HandleVietnameseSingleWordBypass() {
        if ((OTHER_CONTROL_KEY && !PLAIN_ARROW) || _keycode == KEY_LEFT || _keycode == KEY_RIGHT) {
            _viBypassWord = false;
            _enCount = 0;
            _enAfterDouble = false;
            startNewSession();
            vAutoSwitchForget();
            return 0;
        }
        bool shift = _currentKeyboardIsJIS ? _jisLogicalShift : ((_flag & kCGEventFlagMaskShift) != 0);
        bool caps = shift || ((_flag & kCGEventFlagMaskAlphaShift) != 0);
        if (IsLetterKey(_keycode)) {
            if (_enCount < MAX_BUFF - 2) _enKeys[_enCount++] = _keycode | (caps ? CAPS_MASK : 0);
            return 1;
        }
        if (_keycode == KEY_DELETE) {
            if (_enCount > 0) {
                _enCount--;
            } else {
                _viBypassWord = false;
                _enAfterDouble = false;
                startNewSession();
                vAutoSwitchForget();
            }
            return 1;
        }
        _viBypassWord = false;
        bool wordEnd = _keycode == KEY_SPACE || _keycode == KEY_COMMA || _keycode == KEY_DOT || _keycode == KEY_SEMICOLON ||
                       _keycode == KEY_RETURN || _keycode == KEY_ENTER ||
                       (shift && (_keycode == KEY_SLASH || _keycode == KEY_1 || _keycode == KEY_QUOTE || _keycode == KEY_0)) ||
                       (vTelexStyle != 0 && (_keycode == KEY_LEFT_BRACKET || _keycode == KEY_RIGHT_BRACKET));
        bool fixAt = wordEnd && _keycode != KEY_RETURN && _keycode != KEY_ENTER;
        bool afterDouble = _enAfterDouble;
        _enAfterDouble = false;
        int count = _enCount;
        _enCount = 0;
        if (afterDouble && fixAt && vAutoSwitchFixDoubledKey(_enKeys, count)) {
            int correctedCount = pData->newCharCount;
            SendEngineOutput();
            RememberAutoFix(correctedCount);
            startNewSession();
            vAutoSwitchForget();
            return 2;
        }
        startNewSession();
        vAutoSwitchForget();
        return 1;
    }

    static bool HandleEnglishKeyForAutoSwitch() {
        if ((OTHER_CONTROL_KEY) && !PLAIN_ARROW) {
            ResetEnglishWord(true);
            _enAfterShortcut = (_flag & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl)) != 0;
            return false;
        }
        bool shift = _currentKeyboardIsJIS ? _jisLogicalShift : ((_flag & kCGEventFlagMaskShift) != 0);
        bool caps = shift || ((_flag & kCGEventFlagMaskAlphaShift) != 0);
        if ((_keycode == KEY_LEFT || _keycode == KEY_RIGHT) && !shift) {
            if (_keycode == KEY_LEFT && _enNavOffset == 0 && (_enCount > 0 || _enPrevN > 0)) {
                memcpy(_enNavKeys, _enKeys, _enCount * sizeof(Uint32));
                _enNavCount = _enCount; _enNavValid = _enValid;
                _enNavAfterDouble = _enAfterDouble; _enNavPrevN = _enPrevN; _enNavOffset = -1;
                StartEnglishWord(false); _enAfterDouble = false; _enPrevN = 0;
                return false;
            }
            if (_enNavOffset < 0) {
                if (_keycode == KEY_LEFT) _enNavOffset--;
                else if (++_enNavOffset == 0) {
                    memcpy(_enKeys, _enNavKeys, _enNavCount * sizeof(Uint32));
                    _enCount = _enNavCount; _enValid = _enNavValid;
                    _enAfterDouble = _enNavAfterDouble; _enPrevN = _enNavPrevN;
                }
                return false;
            }
        }
        _enNavOffset = 0;
        if (IsLetterKey(_keycode)) {
            if (_enCount < MAX_BUFF - 2) _enKeys[_enCount++] = _keycode | (caps ? CAPS_MASK : 0);
            else _enValid = false;
            _enAfterShortcut = false;
            return false;
        }
        if (_keycode == KEY_DELETE) {
            if (_enCount == 0) { _enPrevN = 0; _enAfterDouble = false; }
            if (_enCount > 0) _enCount--;
            else if (!_enAfterShortcut) _enValid = false;
            return false;
        }
        if (IS_NUMBER_KEY(_keycode) && !shift) {
            _enValid = _enCount == 0 && _enValid;
            _enCount = 0;
            _enPrevN = 0;
            _enAfterDouble = false;
            return false;
        }
        bool wordEnd = _keycode == KEY_SPACE || _keycode == KEY_COMMA || _keycode == KEY_DOT || _keycode == KEY_SEMICOLON ||
                       _keycode == KEY_RETURN || _keycode == KEY_ENTER ||
                       (shift && (_keycode == KEY_SLASH || _keycode == KEY_1 || _keycode == KEY_QUOTE || _keycode == KEY_0)) ||
                       (vTelexStyle != 0 && (_keycode == KEY_LEFT_BRACKET || _keycode == KEY_RIGHT_BRACKET));
        bool fixAt = wordEnd && _keycode != KEY_RETURN && _keycode != KEY_ENTER;
        int count = _enCount;
        bool valid = _enValid;
        bool afterDouble = _enAfterDouble;
        _enAfterDouble = false;
        if (afterDouble && fixAt && vAutoSwitchFixDoubledKey(_enKeys, count)) {
            StartEnglishWord(IsWordStartKey(_keycode, shift));
            _enPrevN = 0;
            int correctedCount = pData->newCharCount;
            SendEngineOutput();
            RememberAutoFix(correctedCount);
            return true;
        }
        StartEnglishWord(IsWordStartKey(_keycode, shift));
        bool checked = fixAt && valid && count >= 2 && !(vOtherLanguage && !_cachedIsEnglishLayout);
        if (_undoneCount > 0) {
            if (count == _undoneCount && !memcmp(_enKeys, _undoneKeys, count * sizeof(Uint32))) checked = false;
            if (wordEnd) _undoneCount = 0;
        }
        const Uint32* previous[2] = {_enPrevKeys[0], _enPrevKeys[1]};
        vAutoSwitchPrevRestored = _enPrevRestored && _enPrevN >= 1;
        bool converted = checked && vAutoSwitchCheckEnglishWord(_enKeys, count, previous, _enPrevCounts, _enPrevN);
        if (!converted && _keycode == KEY_SPACE && valid && count >= 1) {
            _enPrevRestored = false;
            memcpy(_enPrevKeys[1], _enPrevKeys[0], sizeof(_enPrevKeys[0]));
            _enPrevCounts[1] = _enPrevCounts[0];
            memcpy(_enPrevKeys[0], _enKeys, count * sizeof(Uint32));
            _enPrevCounts[0] = count;
            if (_enPrevN < 2) _enPrevN++;
        } else {
            _enPrevN = 0;
        }
        if (!converted) return false;

        int correctedCount = pData->newCharCount;
        SendEngineOutput();
        RememberAutoFix(correctedCount);
        AutoSwitchTo(1);
        return true;
    }

    int ConvertKeyStringToKeyCode(NSString *keyString, CGKeyCode fallback) {
        if (keyString == nil || [keyString length] == 0) return fallback;
        unichar ch = [keyString characterAtIndex:0];
        if (ch < 128) {
            switch (ch) {
                case 'a': case 'A': return 0;
                case 'b': case 'B': return 11;
                case 'c': case 'C': return 8;
                case 'd': case 'D': return 2;
                case 'e': case 'E': return 14;
                case 'f': case 'F': return 3;
                case 'g': case 'G': return 5;
                case 'h': case 'H': return 4;
                case 'i': case 'I': return 34;
                case 'j': case 'J': return 38;
                case 'k': case 'K': return 40;
                case 'l': case 'L': return 37;
                case 'm': case 'M': return 46;
                case 'n': case 'N': return 45;
                case 'o': case 'O': return 31;
                case 'p': case 'P': return 35;
                case 'q': case 'Q': return 12;
                case 'r': case 'R': return 15;
                case 's': case 'S': return 1;
                case 't': case 'T': return 17;
                case 'u': case 'U': return 32;
                case 'v': case 'V': return 9;
                case 'w': case 'W': return 13;
                case 'x': case 'X': return 7;
                case 'y': case 'Y': return 16;
                case 'z': case 'Z': return 6;
                case '1': case '!': return 18;
                case '2': case '@': return 19;
                case '3': case '#': return 20;
                case '4': case '$': return 21;
                case '5': case '%': return 23;
                case '6': case '^': return 22;
                case '7': case '&': return 26;
                case '8': case '*': return 28;
                case '9': case '(': return 25;
                case '0': case ')': return 29;
                case '`': case '~': return 50;
                case '-': case '_': return 27;
                case '=': case '+': return 24;
                case '[': case '{': return 33;
                case ']': case '}': return 30;
                case '\\': case '|': return 42;
                case ';': case ':': return 41;
                case '\'': case '"': return 39;
                case ',': case '<': return 43;
                case '.': case '>': return 47;
                case '/': case '?': return 44;
                default: return fallback;
            }
        }
        return fallback;
    }

    CGKeyCode ConvertEventToKeyboadLayoutCompatKeyCode(CGEventRef keyEvent, CGKeyCode fallbackKeyCode) {
        NSEvent *kbLayoutCompatEvent = [NSEvent eventWithCGEvent:keyEvent];
        NSString *kbLayoutCompatKeyString = kbLayoutCompatEvent.charactersIgnoringModifiers;
        return ConvertKeyStringToKeyCode(kbLayoutCompatKeyString, fallbackKeyCode);
    }

    /**
     * MAIN HOOK entry.
     */
    CGEventRef VKEngineCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon) {
        if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
            VKReEnableEventTap();
            return event;
        }

        if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) == VKEY_EVENT_TAG) {
            return event;
        }
        if (CGEventGetIntegerValueField(event, kCGEventSourceStateID) == CGEventSourceGetSourceStateID(myEventSource)) {
            return event;
        }

        if (_vkEngineSuspended) {
            return event;
        }

        _flag = CGEventGetFlags(event);
        _keycode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        _physicalKeycode = _keycode;

        CFAbsoluteTime currentKeystrokeTime = 0;
        if (type == kCGEventKeyDown) {
            const int64_t keyboardType = CGEventGetIntegerValueField(event, kCGKeyboardEventKeyboardType);
            if (keyboardType != _lastKeyboardType) {
                const bool hardwareIsJIS = KBGetLayoutType((SInt16)keyboardType) == kKeyboardJIS;
                if (!_hasHardwareKeyboardEvent.load() || hardwareIsJIS != _hardwareKeyboardIsJIS) {
                    _hardwareKeyboardIsJIS = hardwareIsJIS;
                    _lastHardwareKeyboardIsJIS.store(hardwareIsJIS);
                    _hasHardwareKeyboardEvent.store(true);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [[NSNotificationCenter defaultCenter] postNotificationName:@"VKHardwareKeyboardDidChange" object:nil];
                    });
                }
                _lastKeyboardType = keyboardType;
            }
            _currentKeyboardIsJIS = VKTreatAsJIS(vKeyboardMode, _hardwareKeyboardIsJIS);
            _jisLogicalShift = false;
            if (_currentKeyboardIsJIS) {
                UniCharCount length = 0;
                _currentEventCharacter = 0;
                CGEventKeyboardGetUnicodeString(event, 1, &length, &_currentEventCharacter);
                if (length == 0) _currentEventCharacter = 0;
            }
            currentKeystrokeTime = CFAbsoluteTimeGetCurrent();
            updateFrontMostAppForEvent(event);
            if (OTHER_CONTROL_KEY) {
                AXInvalidateFocusCache();
            }
        }

        if (_frontMostIsExcluded) {
            _lastFlag = 0;
            _modifierChordUsed = false;
            return event;
        }

        if (type == kCGEventKeyDown && _currentKeyboardIsJIS) {
            const auto logical = VKJISKeyForEngine(_physicalKeycode, (_flag & kCGEventFlagMaskShift) != 0);
            _keycode = logical.keycode;
            _jisLogicalShift = logical.shift;
        }
        if (type == kCGEventKeyDown && !_currentKeyboardIsJIS && vPerformLayoutCompat) {
            CGKeyCode originalKeyCode = _keycode;
            if (originalKeyCode < 128) {
                if (_compatKeyCodeCache[originalKeyCode] == 0xFFFF) {
                    _compatKeyCodeCache[originalKeyCode] = ConvertEventToKeyboadLayoutCompatKeyCode(event, originalKeyCode);
                }
                _keycode = _compatKeyCodeCache[originalKeyCode];
            } else {
                _keycode = ConvertEventToKeyboadLayoutCompatKeyCode(event, _keycode);
            }
        }

        // Language keys (英数 / かな) take priority over saved shortcuts using 102/104.
        auto languageKeyAction = VKLanguageKeyNotHandled;
        if (type == kCGEventKeyDown) {
            languageKeyAction = VKLanguageKeyActionForMode(vKeyboardMode, _physicalKeycode, vUseJISLanguageKeys != 0,
                _frontMostIsExcluded,
                (_flag & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate)) != 0,
                _cachedIsEnglishLayout);
            if (languageKeyAction == VKLanguageKeyPassToSystem) {
                RequestNewSession();
                _lastFlag = 0;
                _lastKeystrokeTime = currentKeystrokeTime;
                return event;
            }
            if (languageKeyAction == VKLanguageKeyToggleLanguage) {
                switchLanguage();
                _lastFlag = 0;
                _hasJustUsedHotKey = true;
                _lastKeystrokeTime = currentKeystrokeTime;
                return NULL;
            }
        }

        // Switch language shortcut
        if (type == kCGEventKeyDown) {
            if (GET_SWITCH_KEY(vSwitchKeyStatus) != HotkeyKeycode()) {
                _lastFlag = 0;
                if (_flag & MODIFIER_FLAGS) _modifierChordUsed = true;
            } else {
                if (GET_SWITCH_KEY(vSwitchKeyStatus) == HotkeyKeycode() &&
                    checkHotKey(vSwitchKeyStatus, _flag, GET_SWITCH_KEY(vSwitchKeyStatus) != 0xFE)) {
                    if (CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat)) return NULL;
                    switchLanguage();
                    _lastFlag = 0;
                    _hasJustUsedHotKey = true;
                    return NULL;
                }
                if (_flag & MODIFIER_FLAGS) _modifierChordUsed = true;
            }
            _hasJustUsedHotKey = _lastFlag != 0;
            if (languageKeyAction == VKLanguageKeyEndWord) {
                RequestNewSession();
                _lastKeystrokeTime = currentKeystrokeTime;
                return event;
            }
        } else if (type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown) {
            _lastFlag = 0;
            if (_flag & MODIFIER_FLAGS) _modifierChordUsed = true;
        } else if (type == kCGEventFlagsChanged && _modifierChordUsed) {
            _lastFlag = 0;
            if (!(_flag & MODIFIER_FLAGS)) _modifierChordUsed = false;
        } else if (type == kCGEventFlagsChanged) {
            if (_lastFlag == 0 || _lastFlag < _flag) {
                _lastFlag = _flag;
            } else if (_lastFlag > _flag) {
                if (checkHotKey(vSwitchKeyStatus, _lastFlag, GET_SWITCH_KEY(vSwitchKeyStatus) != 0xFE)) {
                    _lastFlag = 0;
                    switchLanguage();
                    _hasJustUsedHotKey = true;
                    return NULL;
                }
                _lastFlag = 0;
                _hasJustUsedHotKey = false;
            }
        }

        if ((type != kCGEventKeyDown) && (type != kCGEventKeyUp) &&
            (type != kCGEventLeftMouseDown) && (type != kCGEventRightMouseDown) &&
            (type != kCGEventOtherMouseDown) &&
            (type != kCGEventLeftMouseDragged) && (type != kCGEventRightMouseDragged))
            return event;

        _proxy = proxy;

        // Turn off Vietnamese/auto-switch when another input language (Japanese, Chinese...) is active.
        if (vOtherLanguage && !_cachedIsEnglishLayout) {
            if (type == kCGEventKeyDown) {
                _lastKeystrokeTime = currentKeystrokeTime;
            }
            return event;
        }

        // Two-step Backspace undo right after an auto-fix (D61)
        bool keepUndo = false;
        if (type == kCGEventKeyDown && _keycode == KEY_DELETE && !(OTHER_CONTROL_KEY) && _autoFixUndo.active) {
            if (!_autoFixUndo.breakGone) {
                _autoFixUndo.breakGone = true;
                _autoFixUndo.removeCount--;
                keepUndo = true;
            } else if (UndoAutoFixWithBackspace()) {
                _lastKeystrokeTime = currentKeystrokeTime;
                return NULL;
            }
        }
        if (type == kCGEventKeyDown || type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown) {
            _autoFixUndo.active = keepUndo;
        }

        // English mode
        if (vLanguage == 0) {
            if (type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown) {
                ResetEnglishWord(true);
                return event;
            }
            if (type != kCGEventKeyDown) {
                return event;
            }
            _lastKeystrokeTime = currentKeystrokeTime;
            if (vAutoSwitchByTyping && HandleEnglishKeyForAutoSwitch()) {
                return NULL;
            }
            return event;
        }

        // Mouse in Vietnamese mode
        if (type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown ||
            type == kCGEventLeftMouseDragged || type == kCGEventRightMouseDragged) {
            RequestNewSession();
            return event;
        }

        // Keyboard in Vietnamese mode
        if (type == kCGEventKeyDown) {
            if (_flag & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl)) {
                AXInvalidateFocusCache();
            }

            if (_viBypassWord) {
                int bypass = HandleVietnameseSingleWordBypass();
                if (bypass == 1) {
                    _lastKeystrokeTime = currentKeystrokeTime;
                    return event;
                }
                if (bypass == 2) {
                    _lastKeystrokeTime = currentKeystrokeTime;
                    return NULL;
                }
            }

            vAutoSwitchRequest = -1;
            Uint8 capsStatus = _currentKeyboardIsJIS
                ? (_jisLogicalShift ? 1 : ((_flag & kCGEventFlagMaskAlphaShift) ? 2 : 0))
                : ((_flag & kCGEventFlagMaskShift) ? 1 : ((_flag & kCGEventFlagMaskAlphaShift) ? 2 : 0));

            vKeyHandleEvent(vKeyEvent::Keyboard,
                            vKeyEventState::KeyDown,
                            _keycode,
                            capsStatus,
                            (OTHER_CONTROL_KEY) && !PLAIN_ARROW);

            if (pData->code == vDoNothing) {
                if (!IsLetterKey(_keycode)) _viPrevRestoredCount = 0;
                _lastKeystrokeTime = currentKeystrokeTime;
                return event;
            } else if (pData->code == vWillProcess || pData->code == vRestore || pData->code == vRestoreAndStartNewSession) {
                bool autoSwitchAtBreak = (vAutoSwitchRequest == 0 && !IsLetterKey(_keycode));
                bool isRepeatVi = false;
                if (autoSwitchAtBreak && _keycode == KEY_SPACE &&
                    _viPrevRestoredCount > 0 && vAutoSwitchRestoredCount == _viPrevRestoredCount) {
                    bool sameLetters = true;
                    for (int i = 0; i < _viPrevRestoredCount; i++) {
                        if ((vAutoSwitchRestoredKeys[i] & CHAR_MASK) != (_viPrevRestoredKeys[i] & CHAR_MASK)) {
                            sameLetters = false;
                            break;
                        }
                    }
                    if (sameLetters) {
                        const int oldBPC = pData->backspaceCount;
                        const int curCount = vAutoSwitchRestoredCount;
                        const Uint32* prevPtr = _viPrevRestoredKeys;
                        const int prevCount = _viPrevRestoredCount;
                        vAutoSwitchPrevRestored = true;
                        isRepeatVi = vAutoSwitchCheckEnglishWord(vAutoSwitchRestoredKeys, curCount, &prevPtr, &prevCount, 1);
                        vAutoSwitchPrevRestored = false;
                        if (isRepeatVi && (int)pData->backspaceCount >= curCount) {
                            pData->backspaceCount = (Byte)((int)pData->backspaceCount - curCount + oldBPC);
                            vAutoSwitchRequest = -1;
                            _viPrevRestoredCount = 0;
                        }
                    }
                }
                int correctedCount = pData->newCharCount;
                SendEngineOutput();
                if (isRepeatVi) {
                    startNewSession();
                    vAutoSwitchForget();
                } else if (vAutoSwitchRequest == 0) {
                    ApplyAutoSwitchToEnglish(correctedCount, autoSwitchAtBreak);
                } else if (!IsLetterKey(_keycode)) {
                    _viPrevRestoredCount = 0;
                }
            }

            _lastKeystrokeTime = currentKeystrokeTime;
            return NULL;
        }

        return event;
    }
}
