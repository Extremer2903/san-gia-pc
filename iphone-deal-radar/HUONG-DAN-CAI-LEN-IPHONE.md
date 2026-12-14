# Hướng Dẫn Cài Web App Săn Giá PC Lên iPhone (Cloudflare Workers Free)

Không cần cài Node.js hay viết code trên máy tính. Anh chỉ cần dán 1 file `worker.js` lên Cloudflare là có Web App chạy 24/7 trên iPhone và tự báo Telegram.

---

## Bước 1: Tạo kho lưu trữ KV trên Cloudflare (1 phút)
1. Vào [Cloudflare Dashboard](https://dash.cloudflare.com/) → menu bên trái chọn **Storage & Databases → Workers KV**.
2. Bấm **Create a namespace**, đặt tên là `DEAL_KV` → bấm **Add**.

---

## Bước 2: Tạo Worker và dán mã nguồn (2 phút)
1. Menu bên trái chọn **Compute (Workers) → Workers & Pages** → bấm **Create** → chọn **Create Worker** (Start with Hello World).
2. Đặt tên Worker (ví dụ: `san-gia-pc`) → bấm **Deploy**.
3. Sau khi tạo xong, bấm **Edit code** (ở góc phải).
4. Mở file `worker.js` trong thư mục này bằng Notepad, bấm `Ctrl+A` → `Ctrl+C` để chép toàn bộ.
5. Quay lại trình duyệt Cloudflare, xóa sạch code mẫu cũ, dán (`Ctrl+V`) nội dung `worker.js` vào → bấm **Deploy** (góc trên bên phải).

---

## Bước 3: Gắn KV, bật tự động quét (Cron) và khóa mã PIN (2 phút)
Quay lại trang chi tiết Worker `san-gia-pc` → mở tab **Settings**:
1. **Gắn kho lưu trữ (Bindings):**
   - Bấm **Add** → chọn **KV namespace**.
   - **Variable name:** nhập chính xác `DEAL_KV`
   - **KV namespace:** chọn `DEAL_KV` vừa tạo ở Bước 1 → bấm **Save**.
2. **Bật lịch tự quét ngầm 24/7 (Trigger Events → Cron Triggers):**
   - Bấm **Add** → chọn **Cron Trigger**.
   - Nhập lịch `*/20 * * * *` (tự quét mỗi 20 phút; dùng khoảng ~144 lượt ghi KV/ngày, hoàn toàn trong mức miễn phí 1.000 lượt/ngày của Cloudflare).
   - Bấm **Add trigger**.
3. **Đặt mã PIN khóa app (nên làm — Variables and Secrets):**
   - Bấm **Add** → chọn kiểu **Secret**.
   - **Variable name:** `APP_PIN`
   - **Value:** nhập mã PIN riêng của anh (ví dụ `2468`) → bấm **Save**.
   - *(Tùy chọn an toàn hơn: anh có thể thêm luôn 2 Secret tên `TELEGRAM_BOT_TOKEN` và `TELEGRAM_CHAT_ID` ở đây, hoặc nhập trực tiếp trong mục Cài đặt trên iPhone).*

---

## Bước 4: Cài ra màn hình chính iPhone (30 giây)
1. Mở **Safari** trên iPhone, vào đường dẫn Worker vừa tạo (dạng `https://san-gia-pc.<tên-miền-của-anh>.workers.dev`).
2. Nhập mã PIN vừa đặt ở Bước 3 (iPhone tự nhớ mã PIN, các lần sau không cần nhập lại).
3. Bấm nút **Chia sẻ (ô vuông có mũi tên lên)** ở cạnh dưới Safari → chọn **Thêm vào Màn hình chính (Add to Home Screen)** → bấm **Thêm**.
4. Mở biểu tượng **Săn Giá PC** ngoài màn hình chính:
   - Vào tab **Cài đặt** → nhập Bot Token + Chat ID → bấm **Gửi tin test** → bật **Bật gửi cảnh báo Telegram tự động** → **Lưu cài đặt**.
   - Quay lại tab **Săn giá** → bấm **Quét tất cả** để kiểm tra 6 nguồn (VOZ F68, Chợ Tốt, Phong Vũ, GearVN, Tân Doanh, KCCShop).

---

## Lưu ý vận hành
- **Kiểm tra nguồn bị chặn IP máy chủ:** Khi bấm mở chi tiết một món, hàng thẻ ở dưới cùng sẽ báo số tin hoặc mã lỗi của từng nguồn (ví dụ `VOZ F68: HTTP 403`). Nếu có nguồn chặn IP Cloudflare, anh nhắn lại để em chuyển riêng nguồn đó sang cách lấy dữ liệu phù hợp.
- **Tự chạy kiểm thử lại trên máy Windows (nếu cần):** Chạy file `tests\run_tests.ps1` bằng PowerShell (dùng nhân Chrome/Edge có sẵn, không cần cài Node.js).
