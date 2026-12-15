#include "VKKeyLayout.h"

// Engine API; keep this adapter independent of the engine's other headers.
extern Uint16 keyCodeToCharacter(const Uint32& keyCode);

VKLanguageKeyAction VKLanguageKeyActionFor(Uint16 physicalKeycode, bool optionEnabled, bool appExcluded,
                                          bool hasCommandControlOption, bool inputSourceIsLatin) {
    if (appExcluded || hasCommandControlOption) return VKLanguageKeyNotHandled;
    if (physicalKeycode != 102 && physicalKeycode != 104) return VKLanguageKeyNotHandled;
    if (!optionEnabled) return VKLanguageKeyEndWord;
    if (physicalKeycode == 104) return VKLanguageKeyPassToSystem;
    if (physicalKeycode == 102) {
        return inputSourceIsLatin ? VKLanguageKeyToggleLanguage : VKLanguageKeyPassToSystem;
    }
    return VKLanguageKeyNotHandled;
}

VKKey VKJISToLogicalKey(Uint16 physicalKeycode, bool shift) {
    switch (physicalKeycode) {
        case 30: return {33, shift};
        case 42: return {30, shift};
        case 33: return {42, shift};
        case 93: return {42, shift};
        case 95: return {43, shift};
        case 94: return {27, true};
        default: return {physicalKeycode, shift};
    }
}

VKKey VKJISKeyForEngine(Uint16 physicalKeycode, bool shift) {
    switch (physicalKeycode) {
        case 19: if (shift) return {KEY_QUOTE, true}; break;          // JIS "
        case 26: if (shift) return {KEY_QUOTE, false}; break;         // JIS '
        case 28: if (shift) return {KEY_9, true}; break;              // JIS (
        case 25: if (shift) return {KEY_0, true}; break;              // JIS )
        case 39: return {static_cast<Uint16>(shift ? KEY_8 : KEY_SEMICOLON), true};        // JIS * / :
        case 41: if (shift) return {KEY_EQUALS, true}; break;         // JIS +
        case 27: if (shift) return {KEY_EQUALS, false}; break;        // JIS =
        case 24: return {static_cast<Uint16>(shift ? KEY_BACKQUOTE : KEY_6), true};        // JIS ~ / ^
        case 22: if (shift) return {KEY_7, true}; break;              // JIS &
        default: break;
    }
    return VKJISToLogicalKey(physicalKeycode, shift);
}

bool VKShouldTreatAsCapsForCharacter(bool isJIS, bool jisLogicalShift, bool shiftFlag,
                                     bool capsLockFlag, bool isLetterKey) {
    return (isJIS ? jisLogicalShift : shiftFlag) || (capsLockFlag && isLetterKey);
}

Uint16 VKLogicalToJISKeycode(Uint16 logicalKeycode) {
    switch (logicalKeycode) {
        case 33: return 30;
        case 30: return 42;
        default: return logicalKeycode;
    }
}

Uint16 VKCurrentKeyCharacter(bool isJIS, Uint16 logicalKeycode, bool caps, Uint16 eventCharacter) {
    const Uint16 logicalCharacter = keyCodeToCharacter(logicalKeycode | (caps ? CAPS_MASK : 0));
    if (logicalCharacter == 0) return 0; // Controls must be resent as key events.
    if (isJIS && eventCharacter != 0) return eventCharacter;
    return logicalCharacter;
}

Uint16 VKJISWordCharacter(Uint32 data) {
    if (data & (CHAR_CODE_MASK | PURE_CHARACTER_MASK)) return 0;
    return keyCodeToCharacter(data);
}

bool VKTreatAsJIS(int keyboardMode, bool hardwareIsJIS) {
    if (keyboardMode == VKKeyboardModeJIS) return true;
    if (keyboardMode == VKKeyboardModeANSI) return false;
    return hardwareIsJIS;
}

VKLanguageKeyAction VKLanguageKeyActionForMode(int keyboardMode, Uint16 physicalKeycode, bool optionEnabled,
                                              bool appExcluded, bool hasCommandControlOption, bool inputSourceIsLatin) {
    if (keyboardMode == VKKeyboardModeANSI) return VKLanguageKeyNotHandled;
    return VKLanguageKeyActionFor(physicalKeycode, optionEnabled, appExcluded,
                                  hasCommandControlOption, inputSourceIsLatin);
}

VKViAutoSwitchAction VKViAutoSwitchActionFor(bool atWordBreak) {
    return atWordBreak ? VKViAutoSwitchKeepVietnamese : VKViAutoSwitchBypassSingleWord;
}

bool VKShouldPersistSmartSwitch(bool isManualSwitch) {
    return isManualSwitch;
}
