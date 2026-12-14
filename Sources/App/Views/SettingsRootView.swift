//
//  SettingsRootView.swift
//  VKey
//
//  Cửa sổ cài đặt gọn nhẹ theo bảng màu song ngữ Việt–Nhật của VKey.
//

import SwiftUI

struct SettingsRootView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            VKDivider()
            Group {
                switch state.selectedPage {
                case .typing:
                    VKPageContent { TypingPage() }
                case .autoSwitch:
                    AutoSwitchPage()
                case .system:
                    SystemPage()
                case .about:
                    AboutPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 540, maxWidth: 540, minHeight: 500, maxHeight: .infinity)
        .background(VKTheme.windowBackground)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            DispatchQueue.main.async {
                if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("settings") == true }) {
                    window.titlebarAppearsTransparent = true
                    window.titleVisibility = .hidden
                    window.isMovableByWindowBackground = true
                    window.minSize = NSSize(width: 540, height: 500)
                    window.maxSize = NSSize(width: 540, height: CGFloat.greatestFiniteMagnitude)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("VKey").font(.system(size: 20, weight: .bold)).foregroundStyle(VKTheme.textPrimary)
                Text("Việt · 日本語").font(.system(size: 11)).foregroundStyle(VKTheme.textSecondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                Circle().fill(state.accessibilityGranted ? VKTheme.ok : VKTheme.warningIcon)
                    .frame(width: 7, height: 7).accessibilityHidden(true)
                Text(state.accessibilityGranted ? "Đã sẵn sàng" : "Cần quyền Trợ năng")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(VKTheme.textSecondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(VKTheme.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(VKTheme.border, lineWidth: 1))
        }
        .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 12)
        .background(VKTheme.sidebarBackground)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(SettingsPage.allCases) { page in
                let selected = state.selectedPage == page
                Button { state.selectedPage = page } label: {
                    HStack(spacing: 6) {
                        if selected {
                            Circle().fill(VKTheme.accent).frame(width: 6, height: 6).accessibilityHidden(true)
                        }
                        Text(page.title)
                            .lineLimit(1)
                            .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? VKTheme.accentText : VKTheme.textSecondary)
                    .padding(.vertical, 6).padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 7).fill(VKTheme.card)
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(VKTheme.border, lineWidth: 1))
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(VKTheme.segmentTrack, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(VKTheme.border, lineWidth: 1))
        .padding(.horizontal, 24).padding(.bottom, 12)
        .background(VKTheme.sidebarBackground)
    }
}
