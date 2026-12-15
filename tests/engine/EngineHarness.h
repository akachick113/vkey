#pragma once

#include "Engine.h"
#include <string>
#include <vector>

namespace engine_test {

struct Key {
    Uint16 keycode;
    Uint8 caps;
    char16_t raw;
};

// Fresh-install settings, independent of the user's saved preferences.
void resetConfiguration();

// Physical ANSI positions; uppercase and shifted symbols carry caps = 1.
std::vector<Key> ansiKeys(const std::string& ascii);

// Physical JIS positions in the ABC layout, preserving the event character.
std::vector<Key> jisKeys(const std::u16string& text);

// Persistent simulated session for multi-step tests (e.g. timed pause after manual switch).
class Session {
public:
    Session(bool isJIS = false, bool handleLanguageKeys = false, bool optionEnabled = false);
    void press(const Key& key);
    void press(const std::vector<Key>& keys);
    void advanceClock(double seconds);
    const std::u16string& text() const { return text_; }

private:
    bool isJIS_;
    bool handleLanguageKeys_;
    bool optionEnabled_;
    vKeyHookState* state_;
    std::u16string text_;
    size_t cursor_ = 0;

    Uint32 enKeys_[MAX_BUFF]{};
    int enCount_ = 0;
    bool enValid_ = true;
    bool enAfterDouble_ = false;
    bool viBypassWord_ = false;
    Uint32 viPrevRestoredKeys_[MAX_BUFF]{};
    int viPrevRestoredCount_ = 0;

    Uint32 enPrevKeys_[2][MAX_BUFF]{};
    int enPrevCounts_[2]{};
    int enPrevN_ = 0;
    bool enPrevRestored_ = false;

    Uint32 enNavKeys_[MAX_BUFF]{};
    int enNavCount_ = 0;
    int enNavPrevN_ = 0;
    int enNavOffset_ = 0;
    bool enNavValid_ = true;
    bool enNavAfterDouble_ = false;

    bool undoActive_ = false;
    bool undoBreakGone_ = false;
    int undoRemove_ = 0;
    int undoLanguage_ = 1;
    std::u16string undoText_;
    Uint32 undoKeys_[MAX_BUFF]{};
    int undoKeyCount_ = 0;
    Uint32 undoneKeys_[MAX_BUFF]{};
    int undoneCount_ = 0;

    double now_ = 100.0;
    double pauseUntil_ = 0.0;
    bool paused_ = false;
    int savedAutoSwitch_ = 1;

    void updatePause();
    void pauseAfterManual();
    void startEnglishWord(bool valid);
    void resetEnglishWord(bool valid);
    void eraseBeforeCursor(size_t count);
    void insertAtCursor(const std::u16string& s);
    void appendRaw(const Key& key);
    void applyEngineOutput(const Key& key, Uint16 logicalKeycode, bool isCaps);
    void rememberFix(int correctedCount, const Key& key, Uint16 logicalKeycode, bool isCaps);
};

std::u16string typeJIS(const std::vector<Key>& keys);
std::u16string typeWithKeyboardMode(int mode, bool hardwareIsJIS, const std::vector<Key>& keys);
// Latin input source, no excluded app or Command/Control/Option. Language keys
// never insert text; their action ends the word just as RequestNewSession does.
std::u16string typeJISWithLanguageKeys(const std::vector<Key>& keys, bool optionEnabled);

// A new text field / engine session for each call. Unicode (code table 0) only.
std::u16string type(const std::vector<Key>& keys);

} // namespace engine_test
