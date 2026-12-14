//
//  SystemPage.swift
//  VKey
//
//  Tích hợp hệ thống: khởi động, biểu tượng, loại trừ ứng dụng, tương thích và cập nhật.
//

import SwiftUI

struct SystemPage: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var updater = UpdateChecker.shared
    @State private var confirmReset = false

    var body: some View {
        VKPageContent {
            VKSectionLabel("KHỞI ĐỘNG & BIỂU TƯỢNG")
            VKCard {
                VKSwitchRow("Khởi động cùng macOS", isOn: $state.runOnStartup)
                VKDivider()
                VKSwitchRow("Hiện bảng điều khiển khi khởi động", isOn: $state.showUIOnStartup)
                VKDivider()
                VKSwitchRow("Biểu tượng đơn sắc trên thanh menu", isOn: $state.grayIcon)
                VKDivider()
                VKSwitchRow("Hiện biểu tượng ở Dock", isOn: $state.showIconOnDock)
            }

            VKSectionLabel("ỨNG DỤNG LOẠI TRỪ")
            AppBundleListEditor(
                apps: $state.excludedApps,
                emptyHint: "Chưa có ứng dụng nào. Kéo thả ứng dụng vào đây, nhấn +, hoặc dùng menu \u{201C}Tắt VKey cho…\u{201D} trên thanh menu.",
                panelMessage: "Chọn ứng dụng để loại trừ (VKey sẽ không xử lý phím trong ứng dụng đó)"
            )
            Text("Trong các ứng dụng này, VKey bỏ qua hoàn toàn — gõ như khi chưa cài (phù hợp terminal, IDE, game…).")
                .font(.footnote)
                .foregroundStyle(VKTheme.textSecondary)

            VKSectionLabel("TƯƠNG THÍCH")
            VKCard {
                VKRow(title: "Sửa lỗi gợi ý của trình duyệt và Excel",
                      subtitle: "Tự bỏ qua trong Adobe/Affinity để không hiện ký tự lỗi (ô vuông ✕).") {
                    Toggle("Sửa lỗi gợi ý của trình duyệt và Excel", isOn: $state.fixRecommendBrowser)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(VKTheme.accent)
                }
                VKDivider()
                VKSwitchRow("Hỗ trợ Trợ năng cho Spotlight, Raycast, Alfred", isOn: $state.fixSpotlight)
                VKDivider()
                VKSwitchRow("Tắt Tiếng Việt khi dùng bàn phím ngôn ngữ khác", isOn: $state.otherLanguage)
                VKDivider()
                VKSwitchRow("Tương thích bố cục bàn phím khác QWERTY", isOn: $state.performLayoutCompat)
            }
            Text("Khi trang Bộ gõ đang gõ kiểu JIS (Tự động với bàn phím JIS, hoặc chọn JIS), tuỳ chọn bố cục khác QWERTY không có tác dụng.")
                .font(.footnote)
                .foregroundStyle(VKTheme.textSecondary)

            VKSectionLabel("CẬP NHẬT")
            VKCard {
                VKSwitchRow(
                    "Tự động kiểm tra cập nhật",
                    isOn: Binding(get: { updater.autoCheckEnabled },
                                  set: { updater.autoCheckEnabled = $0 })
                )
                VKDivider()
                VKSwitchRow(
                    "Tự động tải và cài đặt khi thoát",
                    isOn: Binding(get: { updater.autoDownloadEnabled },
                                  set: { updater.autoDownloadEnabled = $0 })
                )
                .disabled(!updater.autoCheckEnabled)
                VKDivider()
                HStack(spacing: 8) {
                    Image(systemName: updateIcon)
                        .foregroundStyle(updateIconColor)
                    Text(updateStatusText)
                        .foregroundStyle(VKTheme.textSecondary)
                        .lineLimit(2)
                    Spacer()
                    if case .checking = updater.status {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Kiểm tra ngay") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                }
                .padding(.vertical, 11).padding(.horizontal, 16)
                if case .available(let info) = updater.status {
                    VKDivider()
                    HStack {
                        Text("Phiên bản \(info) đã sẵn sàng.")
                        Spacer()
                        Button("Cập nhật…") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                            .buttonStyle(VKPrimaryButtonStyle())
                    }
                    .padding(.vertical, 11).padding(.horizontal, 16)
                }
                if let lastCheck = updater.lastCheckDate {
                    VKDivider()
                    Text("Kiểm tra lần cuối: \(lastCheck.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(VKTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 11).padding(.horizontal, 16)
                }
                if let notice = updater.availabilityNotice {
                    VKDivider()
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(VKTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 11).padding(.horizontal, 16)
                }
            }

            VKCard {
                HStack {
                    Text("Khôi phục toàn bộ cài đặt về mặc định.")
                        .foregroundStyle(VKTheme.textSecondary)
                    Spacer()
                    Button("Cài đặt mặc định", role: .destructive) { confirmReset = true }
                        .buttonStyle(.bordered)
                }
                .padding(.vertical, 11).padding(.horizontal, 16)
            }
        }
        .confirmationDialog("Bạn có chắc chắn muốn thiết lập lại cấu hình mặc định?",
                            isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Khôi phục mặc định", role: .destructive) {
                state.resetToDefaults()
            }
            Button("Huỷ", role: .cancel) {}
        }
    }

    private var updateStatusText: String {
        switch updater.status {
        case .idle:        return "Phiên bản hiện tại \(updater.currentVersion)."
        case .checking:    return "Đang kiểm tra cập nhật…"
        case .upToDate:    return "Bạn đang dùng bản mới nhất (\(updater.currentVersion))."
        case .available(let info): return "Đã có bản \(info)."
        case .failed(let msg):     return msg
        }
    }

    private var updateIcon: String {
        switch updater.status {
        case .available: return "arrow.down.circle.fill"
        case .failed:    return "exclamationmark.triangle"
        case .upToDate:  return "checkmark.circle"
        default:         return "arrow.triangle.2.circlepath"
        }
    }

    private var updateIconColor: Color {
        switch updater.status {
        case .available, .upToDate: return VKTheme.ok
        case .failed:               return VKTheme.warningIcon
        default:                    return VKTheme.textSecondary
        }
    }
}
