//
//  AutoSwitchPage.swift
//  VKey
//
//  Tuỳ chọn Tự chuyển Anh/Việt và nhớ ngôn ngữ theo ứng dụng.
//

import SwiftUI

struct AutoSwitchPage: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VKPageContent {
            VKSectionLabel("TỰ CHUYỂN KHI GÕ")
            VKCard {
                VKRow(title: "Tự chuyển Anh/Việt",
                      subtitle: "Khi đang ở Tiếng Việt: tự khôi phục từ tiếng Anh mà không đổi sang chế độ Anh. Khi đang ở Tiếng Anh: tự sửa từ tiếng Việt và chuyển về Tiếng Việt. Nhấn ⌫ hai lần ngay sau đó để hoàn tác.") {
                    Toggle("Tự chuyển Anh/Việt", isOn: $state.autoSwitchByTyping)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(VKTheme.accent)
                }
                VKDivider()
                VKRow(title: "Tạm dừng 5 giây sau khi chuyển tay",
                      subtitle: "Khi bạn tự đổi bằng phím tắt hoặc 英数, VKey tạm không tự chuyển trong 5 giây.") {
                    Toggle("Tạm dừng 5 giây sau khi chuyển tay", isOn: $state.pauseAutoAfterManual)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(VKTheme.accent)
                        .disabled(!state.autoSwitchByTyping)
                }
                .opacity(state.autoSwitchByTyping ? 1 : 0.5)
            }

            VKSectionLabel("NHỚ THEO ỨNG DỤNG")
            VKCard {
                VKRow(title: "Tự nhớ ngôn ngữ cho từng ứng dụng",
                      subtitle: "Ghi nhớ chế độ Việt/Anh riêng cho từng ứng dụng khi bạn tự bấm đổi; tự chuyển sẽ không ghi đè lựa chọn này.") {
                    Toggle("Tự nhớ ngôn ngữ cho từng ứng dụng", isOn: $state.useSmartSwitchKey)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(VKTheme.accent)
                }
            }

            Text("Bạn có thể bật hoặc tắt Tự chuyển riêng cho ứng dụng đang mở ngay từ biểu tượng VKey trên thanh menu.")
                .font(.footnote)
                .foregroundStyle(VKTheme.textSecondary)
        }
    }
}
