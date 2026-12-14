# PC Price Hunter — Công cụ săn giá linh kiện PC & đồ điện tử

Công cụ chạy cục bộ trên **Windows (0 cài đặt thêm Python/Node)**, tự động quét giá từ các chuỗi linh kiện PC Việt Nam và nguồn hàng 2nd người dùng, lưu lịch sử đáy giá và gửi cảnh báo ngay lập tức qua **Telegram**.

## 1. Cách mở nhanh
- Bấm đúp vào file `Chay-SanGia.bat` trong thư mục này.
- Trình duyệt sẽ tự mở giao diện tiếng Việt tại: `http://127.0.0.1:8787`
- Trong lúc cửa sổ chạy còn mở, tool sẽ tự động quét lại định kỳ (mặc định 15 phút/lần) và gửi cảnh báo Telegram khi phát hiện deal đạt ngưỡng hoặc tin 2nd mới.

## 2. Nguồn dữ liệu hỗ trợ
- **Tự động quét ngầm (đã kiểm chứng thực tế):**
  - **Hàng 2nd người dùng:** **VOZ F68** (box Mua bán Máy tính để bàn, đọc RSS theo từng dòng bài rao + lọc bỏ bài Tìm mua/Trade/Đã bán, gắn khu vực SG/HN/TQ) và **Chợ Tốt** (lọc đồ điện tử, chọn được Toàn quốc hoặc riêng TP.HCM).
  - **Hàng mới (Shop PC VN):** Phong Vũ, GearVN, Tân Doanh, KCCShop.
- **Kéo giá an toàn 1-click (không vượt anti-bot, không khóa tài khoản):**
  - **Facebook Marketplace, Shopee, Lazada:** mở link tìm kiếm có sẵn trong giao diện → bấm Bookmarklet **⚡ Hốt giá về PC Hunter** → dán vào tab *Kéo Giá* để gộp vào bảng so sánh, lưu lịch sử giá và kích hoạt cảnh báo Telegram.

## 3. Bật cảnh báo Telegram
1. Mở tab **🔔 Cảnh Báo Telegram & Lịch Quét** trên giao diện web.
2. Nhập **Bot Token** (tạo qua `@BotFather` hoặc dùng bot riêng) và **Chat ID** (lấy qua `@userinfobot`).
3. Bấm **Gửi tin nhắn test Telegram** để kiểm tra, sau đó tích **Bật gửi cảnh báo Telegram tự động** và bấm **Lưu cấu hình**.

## 4. (Tùy chọn) Tự chạy ngầm khi mở máy Windows
- Bật: mở PowerShell và chạy `.\Cai-TuDongChay.ps1`
- Tắt: chạy `.\Cai-TuDongChay.ps1 -Uninstall`
