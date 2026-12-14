# VKey — Bộ gõ tiếng Việt cho macOS

**VKey** là bộ gõ tiếng Việt cho macOS kết hợp engine **Tự chuyển Anh/Việt** từ [Vikey](https://github.com/tonyminibot/Vikey) với hỗ trợ bàn phím **JIS** và bộ gõ tiếng Nhật của macOS. Giao diện SwiftUI gọn nhẹ, hỗ trợ macOS 14+.

## Tính năng

- **Tự chuyển Anh/Việt khi gõ:** nhận diện từ tiếng Anh trong chế độ tiếng Việt (hoặc từ tiếng Việt khi gõ Telex ở chế độ tiếng Anh) theo ngữ cảnh, tránh chạm vào từ lập trình (`var`, `const`, `git push`, `my_var`…).
- **Hoàn tác nhanh & tạm dừng thông minh:** nhấn `⌫` lần 1 để xoá dấu cách, lần 2 để hoàn tác từ vừa tự sửa; tự tạm dừng 5 giây sau khi chuyển chế độ bằng tay; nhấn `Enter` giữ nguyên chữ trên màn hình.
- **Kiểu gõ Telex & chính tả:** hỗ trợ Telex, Telex đơn giản 1, Telex đơn giản 2; đặt dấu kiểu mới / cũ (`hoà`/`hòa`); tuỳ chọn chính tả teencode (`zui zẻ`, `gòy`, `thík`…).
- **Bàn phím JIS & tiếng Nhật:** gõ đúng ký tự và dấu câu trên layout JIS; chọn bàn phím Tự động / JIS (Nhật) / Tiếng Anh (US) ở trang Bộ gõ và menu thanh menu; `かな` sang tiếng Nhật, `英数` về Latin / đổi Việt ⇄ Anh (luôn kết thúc từ đang gõ).
- **Phím tắt & tương thích:** phím tắt tuỳ chỉnh kèm cảnh báo trùng phím tắt đang bật của macOS; nhớ ngôn ngữ theo ứng dụng, bật/tắt tự chuyển theo từng ứng dụng, loại trừ ứng dụng; hỗ trợ Trợ năng cho Spotlight, Raycast, Alfred; icon VI / EN / あ tự đổi màu theo thanh menu.
- **Cập nhật & hệ thống:** cập nhật trong ứng dụng bằng Sparkle; khởi động cùng macOS qua `SMAppService`; event tap tự hồi phục khi bị hệ thống tắt.

## Cấu trúc

```
VKey/
├── project.yml              # đặc tả XcodeGen
├── scripts/make_icon.swift  # sinh app icon bằng CoreGraphics
└── Sources/
    ├── Engine/              # engine C++ (tự chuyển Anh/Việt & Telex từ Vikey)
    ├── Platform/            # glue ObjC++: event tap, bridge engine ↔ Swift
    │   ├── VKGlobals.h      # khai báo biến cấu hình cho Swift
    │   ├── VKBridge.h/.mm   # facade: tap lifecycle, cấu hình engine ↔ UI
    │   ├── VKKeyLayout.h/.cpp # ánh xạ bàn phím JIS (hàm thuần)
    │   └── VKEngineHook.mm  # CGEventTap callback + key synthesis + auto-switch
    ├── App/                 # SwiftUI: VKeyApp, SettingsRootView (4 thẻ), AppState
    └── Support/             # Info.plist, VKey.entitlements, VKey-Bridging-Header.h, assets
```

## Build

Yêu cầu: macOS 14+, Xcode 16+ (đã kiểm thử với Xcode 26.5 trên macOS 26.5),
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
cd vkey
swift scripts/make_icon.swift Sources/Support/Assets.xcassets/AppIcon.appiconset  # nếu muốn sinh lại icon
xcodegen generate
xcodebuild -project VKey.xcodeproj -scheme VKey -configuration Release -derivedDataPath build
open build/Build/Products/Release/   # chứa VKey.app
```

Release ký bằng chứng chỉ Apple Development của chủ dự án, team `8C4YAMZSGP`.
Người khác tự build có thể dùng Debug (`scripts/check.sh`) hoặc thêm
`CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` vào lệnh `xcodebuild` ở trên.
Debug có bundle id riêng `io.github.akachick113.vkey.debug` và tên **VKey Debug**.

## Cài đặt & cấp quyền

1. **Thoát các bộ gõ tiếng Việt khác đang chạy** (hai bộ gõ event tap cùng lúc sẽ
   xử lý mỗi phím hai lần).
2. Tải `VKey-<version>.zip` ở [GitHub Releases](https://github.com/akachick113/vkey/releases),
   giải nén, kéo `VKey.app` vào **Applications**. Cập nhật tự động chỉ chạy khi
   app nằm trực tiếp trong `/Applications`.
3. App **chưa notarize**, nên lần mở đầu macOS báo **“VKey” không được mở** (“VKey” Not Opened): bấm **Xong** (Done),
   vào Cài đặt hệ thống → Quyền riêng tư & Bảo mật, cuối mục **Bảo mật** bấm **Vẫn mở** (Open Anyway) cạnh dòng về VKey,
   rồi xác thực bằng Touch ID hoặc mật khẩu. Hoặc chạy `xattr -dr com.apple.quarantine /Applications/VKey.app` trước
   khi mở.
4. Cấp quyền **Trợ năng (Accessibility)**: Cài đặt hệ thống → Quyền riêng tư & Bảo mật →
   Trợ năng → bật **VKey** (tên file app). App tự phát hiện quyền và bắt đầu hoạt động,
   không cần mở lại.
5. Bật **Japanese – Romaji** trong Nguồn nhập.
   **⌥Z** chuyển Việt/Anh; tuỳ chọn 英数 / かな ở Bảng điều khiển → Bộ gõ.

> **Chữ ký ứng dụng**: Debug ký ad-hoc và có bundle id riêng; Release ký Apple
> Development team `8C4YAMZSGP` của chủ dự án, không có Developer ID và chưa notarize.
> Khi thay đổi định danh ký, macOS có thể yêu cầu cấp lại quyền Trợ năng.

## Auto update và phát hành

Xem [hướng dẫn cập nhật](docs/UPDATES.md) để tạo gói và feed Sparkle đã ký,
kiểm thử và phát hành.

## Nguồn gốc & giấy phép

VKey là bản sửa đổi dựa trên engine [OpenKey](https://github.com/tuyenvm/OpenKey) (© Tuyen Mai) và
[Vikey](https://github.com/tonyminibot/Vikey) (© Đinh Quang Trung), phát hành theo
[GPL-3.0](LICENSE); ghi công đầy đủ tại [NOTICE.md](NOTICE.md).
