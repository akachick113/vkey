//
//  AboutPage.swift
//  VKey
//
//

import SwiftUI

struct AboutPage: View {
    @ObservedObject private var updater = UpdateChecker.shared
    private var versionShort: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
    private var versionBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 8)

                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 84, height: 84)
                            .shadow(color: .black.opacity(0.18), radius: 10, y: 5)
                    }

                    Text("VKey")
                        .font(.system(size: 26, weight: .bold))
                        .padding(.top, 6)

                    Text("Bộ gõ Tiếng Việt cho macOS · tự chuyển Anh/Việt & hỗ trợ JIS")
                        .font(.callout)
                        .foregroundStyle(VKTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)

                    Text("Phiên bản \(versionShort) (\(versionBuild))")
                        .font(.system(size: 11))
                        .foregroundStyle(VKTheme.textSecondary)
                        .padding(.top, 6)

                    Button("Kiểm tra cập nhật") {
                        updater.checkForUpdates()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!updater.canCheckForUpdates)
                    .controlSize(.small)
                    .padding(.top, 8)

                    VStack(spacing: 8) {
                        InfoRow(icon: "arrow.left.arrow.right",
                                title: "Tự chuyển Anh/Việt",
                                caption: "Tự nhận diện và sửa từ Anh/Việt theo ngữ cảnh khi gõ Telex, hoàn tác nhanh bằng ⌫.")
                        InfoRow(icon: "keyboard",
                                title: "Bàn phím JIS & 日本語",
                                caption: "Gõ đúng layout JIS và chuyển nhanh Nhật ⇄ Việt ⇄ Anh bằng phím かな / 英数.")
                        InfoRow(icon: "speedometer",
                                title: "Gọn nhẹ & tương thích",
                                caption: "Engine C++ tối ưu, nhớ ngôn ngữ theo ứng dụng, hỗ trợ Spotlight, Raycast, Alfred.")
                    }
                    .padding(.top, 14)
                    .padding(.horizontal, 24)

                    Spacer(minLength: 12)

                    Text("Phát triển bởi **Trung Đức** (akachick113) · © 2026")
                        .font(.system(size: 11))
                        .foregroundStyle(VKTheme.textSecondary)

                    HStack(spacing: 16) {
                        Link("Mã nguồn", destination: URL(string: "https://github.com/akachick113/vkey")!)
                        Link("Ghi công", destination: URL(string: "https://github.com/akachick113/vkey/blob/main/NOTICE.md")!)
                        Link("Giấy phép GPL v3", destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!)
                    }
                    .foregroundStyle(VKTheme.accentText)
                    .tint(VKTheme.accentText)
                    .font(.system(size: 11))
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: proxy.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(VKTheme.textPrimary).tint(VKTheme.accent)
    }
}

private struct InfoRow: View {
    let icon: String
    let title: String
    let caption: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(VKTheme.accent)
                .frame(width: 32, height: 32)
                .background(VKTheme.segmentTrack, in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(VKTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VKTheme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(VKTheme.border, lineWidth: 1)
        )
    }
}
