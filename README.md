# Mac System Monitor

Công cụ giám sát hệ thống macOS siêu nhẹ (Pin, RAM, CPU và tiến trình chạy nền như Zalo Bridge), gửi cảnh báo qua Telegram (hỗ trợ đa Topic) và đi kèm **Menu Bar App** để bật/tắt nhanh.

---

## 1. Tính năng chính

- **Giám sát Pin:** Cảnh báo khi pin yếu / khẩn cấp kèm **dự báo thời gian còn lại** trước khi tắt nguồn; tự động báo khi cắm sạc lại.
- **Giám sát RAM & CPU:** Đo đạc siêu nhẹ (`vm_stat`, `ps` chia theo số nhân CPU), báo khi vượt ngưỡng và báo khi hệ thống ổn định trở lại.
- **Giám sát tiến trình (`WATCH_PROCESS`):** Kiểm tra tiến trình chạy nền (ví dụ `zalo-bridge`), báo ngay khi tiến trình ngừng chạy hoặc khởi động lại.
- **Hỗ trợ đa Topic Telegram:** Tách riêng kênh/topic nhận cảnh báo Pin và cảnh báo Hệ thống.
- **Chống spam thông báo:** Cơ chế cooldown theo từng loại cảnh báo (`state/`), chỉ ghi cooldown khi gửi Telegram thành công.
- **Tối ưu tài nguyên:** LaunchAgent chạy với `ProcessType = Background` và `LowPriorityIO = true` (ưu tiên nhân tiết kiệm điện E-cores), tự động cắt gọn log khi vượt 1MB.
- **Menu Bar App (`MacSystemMonitor.app`):** App native Swift siêu nhẹ (`🟢` / `⚪️` trên thanh trạng thái, ẩn khỏi Dock) để bật/tắt giám sát hoặc kiểm tra ngay.

---

## 2. Cấu trúc thư mục

```text
mac-system-monitor/
├── .env.example        # Mẫu cấu hình Telegram, ngưỡng cảnh báo và tiến trình
├── .gitignore          # Chặn đẩy .env, state/, *.log, *.app/ lên GitHub
├── config.sh           # Đọc .env, gửi Telegram (có timeout 10s), quản lý cooldown & log
├── monitor.sh          # Script kiểm tra Pin, RAM, CPU và tiến trình WATCH_PROCESS
├── install.sh          # Cài đặt LaunchAgent tự chạy nền theo chu kỳ CHECK_INTERVAL
├── MenuBarApp.swift    # Mã nguồn App Menu Bar (Swift/Cocoa)
├── build_app.sh        # Biên dịch MacSystemMonitor.app
├── LICENSE             # Giấy phép MIT
└── README.md           # Tài liệu hướng dẫn
```

---

## 3. Cấu hình (`.env`)

Tạo file `.env` từ mẫu:

```bash
cp .env.example .env
```

Mở `.env` và điền các thông số:

| Biến | Mô tả | Ví dụ |
| :--- | :--- | :--- |
| `TELEGRAM_BOT_TOKEN` | Token bot lấy từ `@BotFather` | `123456:ABC-DEF...` |
| `TELEGRAM_CHAT_ID` | ID nhóm hoặc chat cá nhân nhận thông báo | `-1001234567890` |
| `TOPIC_ID_BATTERY` | ID Topic cho cảnh báo Pin (để trống nếu không dùng Forum Topic) | `12` |
| `TOPIC_ID_SYSTEM` | ID Topic cho cảnh báo RAM / CPU / Tiến trình | `15` |
| `BATTERY_LEVELS` | Các mốc % pin cảnh báo (cách nhau dấu phẩy; `≤10%` nhắc mỗi 5p) | `70,50,30,20,10` |
| `RAM_LEVELS` | Các mốc % RAM cảnh báo (`≥95%` nhắc mỗi 5p) | `80,90,95` |
| `CPU_LEVELS` | Các mốc % CPU cảnh báo (`≥95%` nhắc mỗi 5p) | `80,90,95` |
| `SSD_THRESHOLD` | Ngưỡng % đầy SSD (`/System/Volumes/Data`) | `95` (hoặc `97`) |
| `THERMAL_THRESHOLD` | Ngưỡng nhiệt độ CPU (`°C`, cần `brew install osx-cpu-temp`) | `85` |
| `DAILY_REPORT_HOUR` | Giờ gửi báo cáo định kỳ (`HH` hoặc `HH:MM`, cách nhau dấu phẩy) | `07:30,14,21` |
| `CHECK_INTERVAL` | Chu kỳ kiểm tra của LaunchAgent (giây) | `300` (5 phút) |
| `ALERT_COOLDOWN` | Thời gian nghỉ giữa 2 lần cảnh báo khẩn cấp (giây) | `300` |
| `WATCH_PROCESS` | Danh sách tiến trình cần giám sát (cách nhau dấu phẩy) | `ZaloBotMenu,telegram-bot-api` |

### Cách tìm & thêm tiến trình vào `WATCH_PROCESS`

1. Mở Terminal và chạy lệnh tìm tên tiến trình đang chạy (ví dụ tìm `zalo` hoặc `node`):
   ```bash
   ps aux | grep -i zalo | grep -v grep
   ```
   Hoặc mở **Activity Monitor** trên macOS để xem cột **Process Name**.
2. Lấy từ khóa đặc trưng của tiến trình (ví dụ `ZaloBotMenu`, `telegram-bot-api`) và điền vào `.env`:
   ```env
   WATCH_PROCESS="ZaloBotMenu,telegram-bot-api"
   ```
3. Lưu `.env` — lần kiểm tra tiếp theo sẽ tự áp dụng ngay (không cần cài lại).

---

## 4. Cài đặt & Sử dụng

### Bước 1: Cài đặt LaunchAgent chạy nền

```bash
chmod +x install.sh
./install.sh
```

Lệnh này sẽ tạo file `~/Library/LaunchAgents/com.mac.system.monitor.plist` và kích hoạt chạy nền mỗi `CHECK_INTERVAL` giây (mặc định `300s` = 5 phút).

### Bước 2: Dùng Menu Bar App (Tùy chọn)

Biên dịch app và đưa vào `/Applications/` (để mở từ Launchpad / Spotlight):

```bash
chmod +x build_app.sh
./build_app.sh
cp -R MacSystemMonitor.app /Applications/
open /Applications/MacSystemMonitor.app
```

Trên thanh Menu Bar sẽ hiện biểu tượng:
- `🟢` — Đang chạy nền (nhận thông báo Telegram).
- `⚪️` — Đang tắt.

Bấm vào biểu tượng để **Bật / Tắt giám sát**, **Kiểm tra ngay**, hoặc **Thoát**.

---

## 5. Quản lý qua Terminal

- **Chạy thử thủ công:**
  ```bash
  ./monitor.sh
  ```
- **Tắt giám sát nền:**
  ```bash
  launchctl bootout "gui/$(id -u)/com.mac.system.monitor"
  ```
- **Bật lại giám sát nền:**
  ```bash
  launchctl bootstrap "gui/$(id -u)" ~/Library/LaunchAgents/com.mac.system.monitor.plist
  ```
- **Xem log:**
  ```bash
  tail -f logs/monitor.err.log
  ```
- **Gỡ cài đặt hoàn toàn:**
  ```bash
  launchctl bootout "gui/$(id -u)/com.mac.system.monitor" 2>/dev/null || true
  rm -f ~/Library/LaunchAgents/com.mac.system.monitor.plist
  rm -rf /Applications/MacSystemMonitor.app
  ```
