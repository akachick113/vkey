#include "EngineHarness.h"
#include "VKKeyLayout.h"
#include "../../Sources/Platform/VKGlobals.h"
#include <algorithm>
#include <cstring>
#include <stdexcept>

// The app defines these in VKBridge.mm; the standalone tests own their copy.
// Note: vTelexStyle and vTeencode are defined inside Sources/Engine/Engine.cpp.
int vLanguage = 1;
int vSwitchKeyStatus = VKEY_DEFAULT_SWITCH_STATUS;
int vCheckSpelling = 1;
int vUseModernOrthography = 1;
int vRestoreIfWrongSpelling = 1;
int vFixRecommendBrowser = 1;
int vUseSmartSwitchKey = 1;
int vAutoSwitchByTyping = 1;
int vPauseAutoAfterManual = 1;
int vOtherLanguage = 1;
int vUseJISLanguageKeys = 1;
int vKeyboardMode = 0;
int vPerformLayoutCompat = 0;
int vFixSpotlight = 1;
int vUseAXReplacement = 1;

namespace engine_test {

static bool isLetterKey(Uint16 key) {
    switch (key) {
        case KEY_A: case KEY_B: case KEY_C: case KEY_D: case KEY_E: case KEY_F: case KEY_G: case KEY_H: case KEY_I:
        case KEY_J: case KEY_K: case KEY_L: case KEY_M: case KEY_N: case KEY_O: case KEY_P: case KEY_Q: case KEY_R:
        case KEY_S: case KEY_T: case KEY_U: case KEY_V: case KEY_W: case KEY_X: case KEY_Y: case KEY_Z:
            return true;
        default:
            return false;
    }
}

static bool isWhitespace(Uint16 key) {
    return key == KEY_SPACE || key == KEY_RETURN || key == KEY_ENTER || key == KEY_TAB;
}

static bool isWordStart(Uint16 key, bool shift) {
    return isWhitespace(key) || (key == KEY_9 && shift) || key == KEY_LEFT_BRACKET || key == KEY_QUOTE;
}

static char16_t charOfData(Uint32 d) {
    return (d & (CHAR_CODE_MASK | PURE_CHARACTER_MASK))
        ? static_cast<char16_t>(d & CHAR_MASK)
        : static_cast<char16_t>(keyCodeToCharacter(d));
}

void resetConfiguration() {
    vLanguage = 1;
    vTelexStyle = 0;
    vCheckSpelling = 1;
    vUseModernOrthography = 1;
    vRestoreIfWrongSpelling = 1;
    vTeencode = 1;
    vAutoSwitchByTyping = 1;
    vPauseAutoAfterManual = 1;
    vSwitchKeyStatus = VKEY_DEFAULT_SWITCH_STATUS;
    vFixRecommendBrowser = 1;
    vUseSmartSwitchKey = 1;
    vOtherLanguage = 1;
    vUseJISLanguageKeys = 1;
    vKeyboardMode = 0;
    vPerformLayoutCompat = 0;
    vFixSpotlight = 1;
    vUseAXReplacement = 1;
    vKeyInit();
    vSetCheckSpelling();
    startNewSession();
    vAutoSwitchForget();
}

std::vector<Key> ansiKeys(const std::string& ascii) {
    struct Position {
        Uint16 code;
        char plain;
        char shifted;
    };
    static const Position positions[] = {
        {KEY_A, 'a', 'A'}, {KEY_B, 'b', 'B'}, {KEY_C, 'c', 'C'},
        {KEY_D, 'd', 'D'}, {KEY_E, 'e', 'E'}, {KEY_F, 'f', 'F'},
        {KEY_G, 'g', 'G'}, {KEY_H, 'h', 'H'}, {KEY_I, 'i', 'I'},
        {KEY_J, 'j', 'J'}, {KEY_K, 'k', 'K'}, {KEY_L, 'l', 'L'},
        {KEY_M, 'm', 'M'}, {KEY_N, 'n', 'N'}, {KEY_O, 'o', 'O'},
        {KEY_P, 'p', 'P'}, {KEY_Q, 'q', 'Q'}, {KEY_R, 'r', 'R'},
        {KEY_S, 's', 'S'}, {KEY_T, 't', 'T'}, {KEY_U, 'u', 'U'},
        {KEY_V, 'v', 'V'}, {KEY_W, 'w', 'W'}, {KEY_X, 'x', 'X'},
        {KEY_Y, 'y', 'Y'}, {KEY_Z, 'z', 'Z'},
        {KEY_1, '1', '!'}, {KEY_2, '2', '@'}, {KEY_3, '3', '#'},
        {KEY_4, '4', '$'}, {KEY_5, '5', '%'}, {KEY_6, '6', '^'},
        {KEY_7, '7', '&'}, {KEY_8, '8', '*'}, {KEY_9, '9', '('},
        {KEY_0, '0', ')'}, {KEY_LEFT_BRACKET, '[', '{'},
        {KEY_RIGHT_BRACKET, ']', '}'}, {KEY_BACKQUOTE, '`', '~'},
        {KEY_MINUS, '-', '_'}, {KEY_EQUALS, '=', '+'},
        {KEY_BACK_SLASH, '\\', '|'}, {KEY_SEMICOLON, ';', ':'},
        {KEY_QUOTE, '\'', '"'}, {KEY_COMMA, ',', '<'},
        {KEY_DOT, '.', '>'}, {KEY_SLASH, '/', '?'},
        {KEY_SPACE, ' ', ' '}, {KEY_TAB, '\t', '\t'},
        {KEY_RETURN, '\n', '\n'}, {KEY_DELETE, '\b', '\b'},
    };
    std::vector<Key> keys;
    for (char ch : ascii) {
        bool found = false;
        for (const auto& position : positions) {
            if (ch == position.plain || ch == position.shifted) {
                keys.push_back({position.code,
                                static_cast<Uint8>(ch != position.plain),
                                static_cast<char16_t>(ch)});
                found = true;
                break;
            }
        }
        if (!found) {
            throw std::invalid_argument("ansiKeys requires printable ASCII, tab, newline or backspace");
        }
    }
    return keys;
}

std::vector<Key> jisKeys(const std::u16string& text) {
    struct Position {
        Uint16 code;
        char16_t plain;
        char16_t shifted;
    };
    static const Position positions[] = {
        {19, u'2', u'"'}, {22, u'6', u'&'}, {24, u'^', u'~'},
        {25, u'9', u')'}, {26, u'7', u'\''}, {27, u'-', u'='},
        {28, u'8', u'('}, {29, u'0', 0}, {30, u'[', u'{'},
        {33, u'@', u'`'}, {39, u':', u'*'}, {41, u';', u'+'},
        {42, u']', u'}'}, {93, u'¥', u'|'}, {94, u'_', u'_'},
    };
    std::vector<Key> keys;
    for (char16_t ch : text) {
        bool found = false;
        for (const auto& position : positions) {
            if (ch != 0 && (ch == position.plain || ch == position.shifted)) {
                keys.push_back({position.code, static_cast<Uint8>(ch != position.plain), ch});
                found = true;
                break;
            }
        }
        if (!found) {
            if (ch > 127 || ch == u'\\') throw std::invalid_argument("Unsupported JIS character");
            const auto key = ansiKeys(std::string(1, static_cast<char>(ch))).front();
            keys.push_back(key);
        }
    }
    return keys;
}

Session::Session(bool isJIS, bool handleLanguageKeys, bool optionEnabled)
    : isJIS_(isJIS),
      handleLanguageKeys_(handleLanguageKeys),
      optionEnabled_(optionEnabled),
      state_(static_cast<vKeyHookState*>(vKeyInit())),
      savedAutoSwitch_(vAutoSwitchByTyping) {
    startNewSession();
    vAutoSwitchForget();
}

void Session::advanceClock(double seconds) {
    now_ += seconds;
    updatePause();
}

void Session::updatePause() {
    if (paused_ && now_ >= pauseUntil_) {
        paused_ = false;
        vAutoSwitchByTyping = savedAutoSwitch_;
        enCount_ = 0;
        enValid_ = false;
    }
}

void Session::pauseAfterManual() {
    if (!vPauseAutoAfterManual) return;
    if (!paused_) savedAutoSwitch_ = vAutoSwitchByTyping;
    paused_ = true;
    pauseUntil_ = now_ + 5.0;
    vAutoSwitchByTyping = 0;
}

void Session::startEnglishWord(bool valid) {
    enCount_ = 0;
    enValid_ = valid;
}

void Session::resetEnglishWord(bool valid) {
    enAfterDouble_ = false;
    viBypassWord_ = false;
    viPrevRestoredCount_ = 0;
    undoneCount_ = 0;
    startEnglishWord(valid);
    enPrevN_ = 0;
    enNavOffset_ = 0;
    vAutoSwitchForget();
}

void Session::eraseBeforeCursor(size_t count) {
    if (count > cursor_) {
        throw std::runtime_error("Invalid erase bounds before cursor");
    }
    text_.erase(cursor_ - count, count);
    cursor_ -= count;
}

void Session::insertAtCursor(const std::u16string& s) {
    text_.insert(cursor_, s);
    cursor_ += s.size();
}

void Session::appendRaw(const Key& key) {
    if (key.keycode == KEY_DELETE) {
        if (cursor_ > 0) eraseBeforeCursor(1);
    } else if (key.keycode == KEY_LEFT) {
        if (cursor_ > 0) cursor_--;
    } else if (key.keycode == KEY_RIGHT) {
        if (cursor_ < text_.size()) cursor_++;
    } else {
        insertAtCursor(std::u16string(1, key.raw));
    }
}

void Session::applyEngineOutput(const Key& key, Uint16 logicalKeycode, bool isCaps) {
    if (state_->backspaceCount > cursor_ || state_->newCharCount > MAX_BUFF) {
        throw std::runtime_error("Invalid engine replacement bounds");
    }
    eraseBeforeCursor(state_->backspaceCount);
    std::u16string out;
    for (int i = state_->newCharCount - 1; i >= 0; --i) {
        const char16_t ch = charOfData(state_->charData[i]);
        if (ch == 0) throw std::runtime_error("Unmapped engine output keycode");
        out.push_back(ch);
    }
    insertAtCursor(out);
    if (state_->code == vRestore || state_->code == vRestoreAndStartNewSession) {
        const auto ch = VKCurrentKeyCharacter(isJIS_, logicalKeycode, isCaps, isJIS_ ? key.raw : 0);
        if (ch != 0) {
            insertAtCursor(std::u16string(1, ch));
        } else {
            appendRaw(key);
        }
    }
    if (state_->code == vRestoreAndStartNewSession) {
        startNewSession();
    }
}

void Session::rememberFix(int correctedCount, const Key& key, Uint16 logicalKeycode, bool isCaps) {
    undoActive_ = false;
    if (vAutoSwitchUndoCount <= 0 || correctedCount <= 0) return;
    for (int x = 0; x < vAutoSwitchUndoCount; x++) {
        if ((vAutoSwitchUndoData[x] & 0xFFFF) == KEY_SPACE && !(vAutoSwitchUndoData[x] & CHAR_CODE_MASK)) return;
    }
    const auto breakChar = VKCurrentKeyCharacter(isJIS_, logicalKeycode, isCaps, isJIS_ ? key.raw : 0);
    if (breakChar == 0) return;
    undoText_.clear();
    for (int x = 0; x < vAutoSwitchUndoCount; x++) {
        char16_t c = charOfData(vAutoSwitchUndoData[x]);
        if (c == 0) return;
        undoText_.push_back(c);
    }
    undoKeyCount_ = 0;
    for (int x = 0; x < vAutoSwitchUndoCount && x < MAX_BUFF; x++) {
        if (vAutoSwitchUndoData[x] & CHAR_CODE_MASK) { undoKeyCount_ = 0; break; }
        undoKeys_[undoKeyCount_++] = vAutoSwitchUndoData[x];
    }
    undoRemove_ = correctedCount + 1;
    undoLanguage_ = vLanguage;
    undoBreakGone_ = false;
    undoActive_ = true;
}

void Session::press(const Key& key) {
    updatePause();

    if (handleLanguageKeys_) {
        const auto action = VKLanguageKeyActionFor(key.keycode, optionEnabled_, false, false, true);
        if (action != VKLanguageKeyNotHandled) {
            undoActive_ = false;
            resetEnglishWord(true);
            if (action == VKLanguageKeyToggleLanguage) {
                pauseAfterManual();
                vLanguage = 1 - vLanguage;
            }
            vKeyHandleEvent(vKeyEvent::Mouse, vKeyEventState::MouseDown, 0);
            return;
        }
    }

    // Two-step Backspace undo (D61)
    bool keepUndo = false;
    if (key.keycode == KEY_DELETE && undoActive_) {
        if (!undoBreakGone_) {
            undoBreakGone_ = true;
            undoRemove_--;
            keepUndo = true;
        } else {
            undoActive_ = false;
            eraseBeforeCursor(undoRemove_);
            insertAtCursor(undoText_);
            if (vLanguage != undoLanguage_) {
                vLanguage = undoLanguage_;
            }
            startNewSession();
            vAutoSwitchForget();
            viPrevRestoredCount_ = 0;
            enCount_ = 0; enValid_ = false; enPrevN_ = 0; enAfterDouble_ = false; undoneCount_ = 0;
            if (vLanguage == 0 && undoKeyCount_ > 0) {
                std::memcpy(enKeys_, undoKeys_, undoKeyCount_ * sizeof(Uint32));
                enCount_ = undoKeyCount_;
                enValid_ = true;
                std::memcpy(undoneKeys_, undoKeys_, undoKeyCount_ * sizeof(Uint32));
                undoneCount_ = undoKeyCount_;
            }
            return;
        }
    }
    undoActive_ = keepUndo;

    const VKKey logical = isJIS_ ? VKJISKeyForEngine(key.keycode, key.caps != 0)
                                 : VKKey{key.keycode, key.caps != 0};
    const bool isCaps = VKShouldTreatAsCapsForCharacter(isJIS_, logical.shift, key.caps == 1,
                                                        key.caps == 2, isLetterKey(logical.keycode));

    if (vLanguage == 0) {
        if (!vAutoSwitchByTyping) {
            appendRaw(key);
            return;
        }
        const bool shift = isJIS_ ? logical.shift : (key.caps == 1);
        if ((logical.keycode == KEY_LEFT || logical.keycode == KEY_RIGHT) && !shift) {
            if (logical.keycode == KEY_LEFT && enNavOffset_ == 0 && (enCount_ > 0 || enPrevN_ > 0)) {
                std::memcpy(enNavKeys_, enKeys_, enCount_ * sizeof(Uint32));
                enNavCount_ = enCount_; enNavValid_ = enValid_;
                enNavAfterDouble_ = enAfterDouble_; enNavPrevN_ = enPrevN_; enNavOffset_ = -1;
                startEnglishWord(false); enAfterDouble_ = false; enPrevN_ = 0;
            } else if (enNavOffset_ < 0) {
                if (logical.keycode == KEY_LEFT) enNavOffset_--;
                else if (++enNavOffset_ == 0) {
                    std::memcpy(enKeys_, enNavKeys_, enNavCount_ * sizeof(Uint32));
                    enCount_ = enNavCount_; enValid_ = enNavValid_;
                    enAfterDouble_ = enNavAfterDouble_; enPrevN_ = enNavPrevN_;
                }
            }
            appendRaw(key);
            return;
        }
        enNavOffset_ = 0;

        if (isLetterKey(logical.keycode)) {
            if (enCount_ < MAX_BUFF - 2) enKeys_[enCount_++] = logical.keycode | (isCaps ? CAPS_MASK : 0);
            else enValid_ = false;
            appendRaw(key);
            return;
        }
        if (logical.keycode == KEY_DELETE) {
            if (enCount_ == 0) { enPrevN_ = 0; enAfterDouble_ = false; }
            if (enCount_ > 0) enCount_--;
            else enValid_ = false;
            appendRaw(key);
            return;
        }
        if (IS_NUMBER_KEY(logical.keycode) && !shift) {
            enValid_ = enCount_ == 0 && enValid_;
            enCount_ = 0;
            enPrevN_ = 0;
            enAfterDouble_ = false;
            appendRaw(key);
            return;
        }

        const bool wordEnd = logical.keycode == KEY_SPACE || logical.keycode == KEY_COMMA ||
                             logical.keycode == KEY_DOT || logical.keycode == KEY_SEMICOLON ||
                             logical.keycode == KEY_RETURN || logical.keycode == KEY_ENTER ||
                             (shift && (logical.keycode == KEY_SLASH || logical.keycode == KEY_1 ||
                                        logical.keycode == KEY_QUOTE || logical.keycode == KEY_0)) ||
                             (vTelexStyle != 0 && (logical.keycode == KEY_LEFT_BRACKET || logical.keycode == KEY_RIGHT_BRACKET));
        const bool fixAt = wordEnd && logical.keycode != KEY_RETURN && logical.keycode != KEY_ENTER;
        const int count = enCount_;
        const bool valid = enValid_;
        const bool afterDouble = enAfterDouble_;
        enAfterDouble_ = false;

        if (afterDouble && fixAt && vAutoSwitchFixDoubledKey(enKeys_, count)) {
            startEnglishWord(isWordStart(logical.keycode, shift));
            enPrevN_ = 0;
            const int corrected = state_->newCharCount;
            applyEngineOutput(key, logical.keycode, isCaps);
            rememberFix(corrected, key, logical.keycode, isCaps);
            return;
        }

        startEnglishWord(isWordStart(logical.keycode, shift));
        bool checked = fixAt && valid && count >= 2;
        if (undoneCount_ > 0) {
            if (count == undoneCount_ && !std::memcmp(enKeys_, undoneKeys_, count * sizeof(Uint32))) checked = false;
            if (wordEnd) undoneCount_ = 0;
        }
        const Uint32* previous[2] = {enPrevKeys_[0], enPrevKeys_[1]};
        vAutoSwitchPrevRestored = enPrevRestored_ && enPrevN_ >= 1;
        const bool converted = checked && vAutoSwitchCheckEnglishWord(enKeys_, count, previous, enPrevCounts_, enPrevN_);
        if (!converted && logical.keycode == KEY_SPACE && valid && count >= 1) {
            enPrevRestored_ = false;
            std::memcpy(enPrevKeys_[1], enPrevKeys_[0], sizeof(enPrevKeys_[0]));
            enPrevCounts_[1] = enPrevCounts_[0];
            std::memcpy(enPrevKeys_[0], enKeys_, count * sizeof(Uint32));
            enPrevCounts_[0] = count;
            if (enPrevN_ < 2) enPrevN_++;
        } else {
            enPrevN_ = 0;
        }
        if (converted) {
            const int corrected = state_->newCharCount;
            applyEngineOutput(key, logical.keycode, isCaps);
            rememberFix(corrected, key, logical.keycode, isCaps);
            vLanguage = 1;
            viPrevRestoredCount_ = 0;
            startNewSession();
            vAutoSwitchForget();
            return;
        }
        appendRaw(key);
        return;
    }

    // Vietnamese mode
    if (viBypassWord_) {
        const bool shift = isJIS_ ? logical.shift : (key.caps == 1);
        if (logical.keycode == KEY_LEFT || logical.keycode == KEY_RIGHT) {
            viBypassWord_ = false;
            enCount_ = 0;
            enAfterDouble_ = false;
            startNewSession();
            vAutoSwitchForget();
        } else if (isLetterKey(logical.keycode)) {
            if (enCount_ < MAX_BUFF - 2) enKeys_[enCount_++] = logical.keycode | (isCaps ? CAPS_MASK : 0);
            appendRaw(key);
            return;
        } else if (logical.keycode == KEY_DELETE) {
            if (enCount_ > 0) {
                enCount_--;
            } else {
                viBypassWord_ = false;
                enAfterDouble_ = false;
                startNewSession();
                vAutoSwitchForget();
            }
            appendRaw(key);
            return;
        } else {
            viBypassWord_ = false;
            const bool wordEnd = logical.keycode == KEY_SPACE || logical.keycode == KEY_COMMA ||
                                 logical.keycode == KEY_DOT || logical.keycode == KEY_SEMICOLON ||
                                 logical.keycode == KEY_RETURN || logical.keycode == KEY_ENTER ||
                                 (shift && (logical.keycode == KEY_SLASH || logical.keycode == KEY_1 ||
                                            logical.keycode == KEY_QUOTE || logical.keycode == KEY_0)) ||
                                 (vTelexStyle != 0 && (logical.keycode == KEY_LEFT_BRACKET || logical.keycode == KEY_RIGHT_BRACKET));
            const bool fixAt = wordEnd && logical.keycode != KEY_RETURN && logical.keycode != KEY_ENTER;
            const bool afterDouble = enAfterDouble_;
            enAfterDouble_ = false;
            const int count = enCount_;
            enCount_ = 0;
            if (afterDouble && fixAt && vAutoSwitchFixDoubledKey(enKeys_, count)) {
                const int corrected = state_->newCharCount;
                applyEngineOutput(key, logical.keycode, isCaps);
                rememberFix(corrected, key, logical.keycode, isCaps);
                startNewSession();
                vAutoSwitchForget();
                return;
            }
            startNewSession();
            vAutoSwitchForget();
            appendRaw(key);
            return;
        }
    }

    vAutoSwitchRequest = -1;
    const Uint8 capsStatus = isJIS_ ? (logical.shift ? 1 : (key.caps == 2 ? 2 : 0)) : key.caps;
    vKeyHandleEvent(vKeyEvent::Keyboard, vKeyEventState::KeyDown, logical.keycode, capsStatus, false);
    if (state_->code == vDoNothing) {
        if (!isLetterKey(logical.keycode)) viPrevRestoredCount_ = 0;
        appendRaw(key);
        return;
    }
    if (state_->code != vWillProcess && state_->code != vRestore &&
        state_->code != vRestoreAndStartNewSession) {
        throw std::runtime_error("Unexpected engine action: " + std::to_string(state_->code));
    }
    const bool atBreak = vAutoSwitchRequest == 0 && !isLetterKey(logical.keycode);
    bool isRepeatVi = false;
    if (atBreak && logical.keycode == KEY_SPACE &&
        viPrevRestoredCount_ > 0 && vAutoSwitchRestoredCount == viPrevRestoredCount_) {
        bool sameLetters = true;
        for (int i = 0; i < viPrevRestoredCount_; i++) {
            if ((vAutoSwitchRestoredKeys[i] & CHAR_MASK) != (viPrevRestoredKeys_[i] & CHAR_MASK)) {
                sameLetters = false;
                break;
            }
        }
        if (sameLetters) {
            const int oldBPC = state_->backspaceCount;
            const int curCount = vAutoSwitchRestoredCount;
            const Uint32* prevPtr = viPrevRestoredKeys_;
            const int prevCount = viPrevRestoredCount_;
            vAutoSwitchPrevRestored = true;
            isRepeatVi = vAutoSwitchCheckEnglishWord(vAutoSwitchRestoredKeys, curCount, &prevPtr, &prevCount, 1);
            vAutoSwitchPrevRestored = false;
            if (isRepeatVi && static_cast<int>(state_->backspaceCount) >= curCount) {
                state_->backspaceCount = static_cast<Byte>(static_cast<int>(state_->backspaceCount) - curCount + oldBPC);
                vAutoSwitchRequest = -1;
                viPrevRestoredCount_ = 0;
            }
        }
    }
    const int corrected = state_->newCharCount;
    applyEngineOutput(key, logical.keycode, isCaps);
    if (isRepeatVi) {
        startNewSession();
        vAutoSwitchForget();
    } else if (vAutoSwitchRequest == 0) {
        vAutoSwitchRequest = -1;
        const auto action = VKViAutoSwitchActionFor(atBreak);
        if (action == VKViAutoSwitchKeepVietnamese) {
            rememberFix(corrected, key, logical.keycode, isCaps);
            startNewSession();
            vAutoSwitchForget();
            viBypassWord_ = false;
            if (logical.keycode == KEY_SPACE && vAutoSwitchRestoredCount > 0 && vAutoSwitchRestoredCount < MAX_BUFF) {
                std::memcpy(viPrevRestoredKeys_, vAutoSwitchRestoredKeys, vAutoSwitchRestoredCount * sizeof(Uint32));
                viPrevRestoredCount_ = vAutoSwitchRestoredCount;
            } else {
                viPrevRestoredCount_ = 0;
            }
        } else {
            undoActive_ = false;
            startNewSession();
            vAutoSwitchForget();
            viBypassWord_ = true;
            viPrevRestoredCount_ = 0;
            enCount_ = 0;
            enValid_ = false;
            enPrevN_ = 0;
            enAfterDouble_ = true;
        }
    } else if (!isLetterKey(logical.keycode)) {
        viPrevRestoredCount_ = 0;
    }
}

void Session::press(const std::vector<Key>& keys) {
    for (const auto& k : keys) press(k);
}

static std::u16string typeKeys(const std::vector<Key>& keys, bool isJIS,
                               bool handleLanguageKeys = false, bool optionEnabled = false) {
    Session session(isJIS, handleLanguageKeys, optionEnabled);
    session.press(keys);
    return session.text();
}

std::u16string type(const std::vector<Key>& keys) {
    return typeKeys(keys, false);
}

std::u16string typeJIS(const std::vector<Key>& keys) {
    return typeKeys(keys, true);
}

std::u16string typeJISWithLanguageKeys(const std::vector<Key>& keys, bool optionEnabled) {
    return typeKeys(keys, true, true, optionEnabled);
}

std::u16string typeWithKeyboardMode(int mode, bool hardwareIsJIS, const std::vector<Key>& keys) {
    return VKTreatAsJIS(mode, hardwareIsJIS) ? typeJIS(keys) : type(keys);
}

} // namespace engine_test
