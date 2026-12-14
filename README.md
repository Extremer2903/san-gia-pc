# Săn Giá PC — Công cụ theo dõi giá linh kiện PC (Windows + iPhone PWA)

Kho mã nguồn gồm 2 phiên bản tự động theo dõi giá linh kiện PC tại Việt Nam (Chợ Tốt, Phong Vũ, GearVN, Tân Doanh, KCCShop, VOZ F68) và gửi cảnh báo qua Telegram khi chạm giá mục tiêu hoặc giảm giá sâu.

## Cấu trúc thư mục

- **`pc-price-hunter/`** — Phiên bản chạy cục bộ trên **Windows** (không cần cài Node.js hay Python), hỗ trợ đầy đủ cả **VOZ F68** (nhờ dùng IP mạng nhà), lịch sử đáy giá và Bookmarklet kéo giá an toàn từ Facebook Marketplace / Shopee / Lazada.
  - Xem hướng dẫn: [`pc-price-hunter/README.md`](pc-price-hunter/README.md)
- **`iphone-deal-radar/`** — Phiên bản **Cloudflare Workers (gói Free) + Web App iPhone (PWA)** chạy 24/7 trên đám mây, lưu trữ qua Cloudflare KV (`DEAL_KV`), tự quét định kỳ bằng Cron Trigger và hỗ trợ khóa mã PIN.
  - Xem hướng dẫn: [`iphone-deal-radar/HUONG-DAN-CAI-LEN-IPHONE.md`](iphone-deal-radar/HUONG-DAN-CAI-LEN-IPHONE.md)

## Bảo mật

- Không lưu `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID`, `APP_PIN` hay `KV Namespace ID` thật trong mã nguồn.
- Bản Windows sử dụng `pc-price-hunter/data/config.json` (đã loại trừ trong `.gitignore`; tham khảo `config.example.json`).
- Bản Cloudflare Workers lưu token/PIN qua **Secrets** hoặc giao diện Cài đặt trên KV.
