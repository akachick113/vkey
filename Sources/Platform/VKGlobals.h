//
//  VKGlobals.h
//  VKey
//
//  Pure-C declarations of the engine configuration globals so Swift can
//  read/write them directly through the bridging header.
//  Definitions live in VKBridge.mm (app-side) and Sources/Engine/Engine.cpp.
//

#ifndef VKGlobals_h
#define VKGlobals_h

// Default language-switch hotkey: ⌥Z, display char 'z' in the top byte.
#define VKEY_DEFAULT_SWITCH_STATUS 0x7A000206
// Marker for "no key assigned" in hotkey bitfields.
#define VKEY_EMPTY_HOTKEY 0xFE0000FE

// NOTE: no extern "C" here on purpose — Engine.h declares the same globals
// with C++ linkage; plain int globals share the same symbol either way.

// See Engine.h for the meaning of each variable.
extern int vLanguage;               // 0: English, 1: Vietnamese
extern int vTelexStyle;             // 0: Telex, 1: Simple Telex 1, 2: Simple Telex 2 (defined in Engine.cpp)
extern int vCheckSpelling;
extern int vUseModernOrthography;
extern int vRestoreIfWrongSpelling;
extern int vTeencode;               // 0: Off, 1: On (defined in Engine.cpp)
extern int vSwitchKeyStatus;        // hotkey bitfield (keycode | modifiers | beep | display char)
extern int vFixRecommendBrowser;
extern int vUseSmartSwitchKey;
extern int vAutoSwitchByTyping;
extern int vPauseAutoAfterManual;
extern int vOtherLanguage;
// Use 英数 / かな to coordinate the system input source and Vietnamese mode.
extern int vUseJISLanguageKeys;
extern int vKeyboardMode;
extern int vPerformLayoutCompat;
// VKey addition: pace synthesized events & skip the empty-char hack in
// Spotlight-like overlay search fields (they process input asynchronously,
// which scrambles fast typing).
extern int vFixSpotlight;
extern int vUseAXReplacement;

#endif /* VKGlobals_h */
