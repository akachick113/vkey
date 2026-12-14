//
//  TypingPage.swift
//  VKey
//
//  Cấu hình bộ gõ gọn nhẹ: chọn bàn phím JIS/ANSI, dải ngôn ngữ Việt·Anh·日本語,
//  kiểu gõ Telex, phím chuyển và tuỳ chọn chính tả (kể cả teencode).
//

import SwiftUI

struct TypingPage: View {
    @EnvironmentObject private var state: AppState

    private var beepBinding: Binding<Bool> {
        Binding {
            state.switchKeyStatus & 0x8000 != 0
        } set: { on in
            if on { state.switchKeyStatus |= 0x8000 } else { state.switchKeyStatus &= ~0x8000 }
        }
    }

    private var keyboardStatus: KeyboardModeStatus.Result {
        KeyboardModeStatus.result(mode: state.keyboardMode, hardwareIsJIS: state.hardwareKeyboardIsJIS)
    }

    private var language: LanguageIndicator {
        .current(isVietnamese: state.isVietnamese, inputSourceIsLatin: state.inputSourceIsLatin)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("Bàn phím")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(VKTheme.textSecondary)
                    Spacer(minLength: 0)
                    VKSegmented(title: "Bàn phím", selection: $state.keyboardMode,
                                options: ["Tự động", "JIS (Nhật)", "Tiếng Anh (US)"])
                        .frame(width: 310)
                }

                if keyboardStatus.isWarning {
                    VKBanner(message: keyboardStatus.message, actionTitle: "Về Tự động") { state.keyboardMode = 0 }
                } else {
                    HStack(spacing: 7) {
                        Circle().fill(VKTheme.ok).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text(keyboardStatus.message).font(.system(size: 12)).foregroundStyle(VKTheme.textSecondary)
                    }
                }
            }

            HStack(spacing: 10) {
                languageTile(.vietnamese, title: "Việt",
                             subtitle: "\(AppState.telexStyleNames[state.telexStyle]) · \(state.autoSwitchByTyping ? "Tự chuyển" : "Unicode")")
                languageTile(.english, title: "Anh", subtitle: "Chữ Latin, không dấu")
                languageTile(.japanese, title: "日本語",
                             subtitle: keyboardStatus.treatsAsJIS ? "Bộ gõ Nhật của macOS" : "Chọn trong menu Nguồn nhập của macOS")
            }

            VKCard {
                VKRow(title: "Kiểu gõ",
                      subtitle: "Telex: [ ra ơ, ] ra ư, w ra ư. Đơn giản 1: [ ] giữ nguyên, w riêng giữ w. Đơn giản 2: [ ] giữ nguyên, w riêng ra ư.") {
                    Picker("Kiểu gõ", selection: $state.telexStyle) {
                        ForEach(AppState.telexStyleNames.indices, id: \.self) {
                            Text(AppState.telexStyleNames[$0]).tag($0)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 175)
                }
                VKDivider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Phím chuyển Việt ⇄ Anh")
                        .font(.system(size: 13))
                        .foregroundStyle(VKTheme.textPrimary)
                    HotkeyEditor(status: $state.switchKeyStatus,
                                 blocksLanguageKeys: state.useJISLanguageKeys && state.keyboardMode != 2)
                    Text("Có thể dùng riêng tổ hợp phím chức năng, ví dụ ⌃⇧ (Control+Shift): bấm giữ rồi thả ra để ghi.")
                        .font(.system(size: 11))
                        .foregroundStyle(VKTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 11)
                .padding(.horizontal, 16)
                VKDivider()
                switchRow("Kêu beep khi chuyển chế độ", beepBinding)
                VKDivider()
                switchRow("Dùng 英数 / かな để chuyển ngôn ngữ", $state.useJISLanguageKeys,
                          subtitle: state.keyboardMode == 2 ? "Không dùng khi chọn bàn phím Tiếng Anh" : "かな: sang tiếng Nhật · 英数: về chữ Latin, bấm lần nữa để đổi Việt ⇄ Anh",
                          disabled: state.keyboardMode == 2)
            }

            VKSectionLabel("CHÍNH TẢ")
            VKCard {
                VKRow(title: "Đặt dấu",
                      subtitle: "Vị trí dấu thanh với oa, oe, uy.") {
                    VKSegmented(title: "Đặt dấu",
                                selection: Binding(
                                    get: { state.modernOrthography ? 0 : 1 },
                                    set: { state.modernOrthography = ($0 == 0) }
                                ),
                                options: ["hoà, thuý", "hòa, thúy"])
                        .frame(width: 190)
                }
                VKDivider()
                switchRow("Kiểm tra chính tả", $state.checkSpelling,
                          subtitle: "Chỉ bỏ dấu khi từ đang gõ đúng quy tắc chính tả tiếng Việt.")
                VKDivider()
                switchRow("Trả lại phím khi sai chính tả", $state.restoreIfWrongSpelling,
                          subtitle: "Khi gõ xong một từ không phải tiếng Việt, trả lại đúng các phím bạn đã gõ.",
                          disabled: !state.checkSpelling)
                VKDivider()
                switchRow("Chính tả teencode", $state.teencode,
                          subtitle: "Giữ các từ chat như zui zẻ, zậy, gòy, thík; từ tiếng Anh như zero, look vẫn giữ nguyên.")
            }
        }
        .tint(VKTheme.accent)
        .foregroundStyle(VKTheme.textPrimary)
    }

    private func switchRow(_ title: String, _ binding: Binding<Bool>, subtitle: String? = nil, disabled: Bool = false) -> some View {
        VKRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(VKTheme.accent)
                .disabled(disabled)
        }
        .opacity(disabled ? 0.5 : 1)
    }

    private func languageTile(_ indicator: LanguageIndicator, title: String, subtitle: String) -> some View {
        let active = language == indicator
        let languageKeys = keyboardStatus.treatsAsJIS && state.useJISLanguageKeys
        let keys = indicator == .japanese ? (languageKeys ? ["かな"] : []) :
            [AppState.hotkeyDescription(state.switchKeyStatus)] + (languageKeys ? ["英数"] : [])
        let label = indicator == .vietnamese ? "Tiếng Việt" : indicator == .english ? "Tiếng Anh" : "Tiếng Nhật, bấm かな để chuyển"
        let tile = VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer(minLength: 0)
                Text(active ? "ĐANG GÕ" : " ")
                    .font(.system(size: 11, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(active ? VKTheme.onAccent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
            }
            Text(title).font(.system(size: 26, weight: .bold))
            Text(subtitle).font(.system(size: 11, weight: active ? .bold : .regular))
                .foregroundStyle(active ? VKTheme.onAccent : VKTheme.textSecondary)
                .frame(height: 30, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            VKKeycapRow(keys: keys, highlighted: active).frame(height: 22, alignment: .leading)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(active ? VKTheme.onAccent : VKTheme.textPrimary)
        .background(active ? VKTheme.accent : VKTheme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? VKTheme.accent : VKTheme.border, lineWidth: 1))
        if indicator == .japanese {
            return AnyView(tile.accessibilityElement(children: .ignore)
                .accessibilityLabel(label + (active ? ", đang gõ" : "")))
        }
        return AnyView(Button { state.isVietnamese = indicator == .vietnamese } label: { tile }
            .buttonStyle(.plain).accessibilityLabel(label + (active ? ", đang gõ" : ""))
            .accessibilityAddTraits(active ? .isSelected : []))
    }
}
