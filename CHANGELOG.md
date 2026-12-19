# Changelog

## [1.0.0] - 2026-12-19

### Added
- **Giám sát hệ thống siêu nhẹ (`monitor.sh`):** Kiểm tra Pin (kèm dự báo thời gian còn lại), RAM (`vm_stat`), CPU (`ps` chuẩn hóa theo số nhân) và tiến trình chạy nền (`WATCH_PROCESS`).
- **Cảnh báo đa mốc & phục hồi:** Hỗ trợ `BATTERY_LEVELS`, `RAM_LEVELS`, `CPU_LEVELS` và tự động báo khi cắm sạc / ổn định / tiến trình chạy lại.
- **Telegram đa Topic & Supergroup (`config.sh`):** Hỗ trợ dán trực tiếp link Topic (`TOPIC_LINKS`), timeout 10s, cooldown chống spam và tự động cắt gọn log (> 1MB).
- **Menu Bar App độc lập (`MacSystemMonitor.app`):**
  - Bật / Tắt giám sát nền (`launchctl bootstrap` / `bootout`).
  - Chọn chu kỳ kiểm tra trực tiếp (`1`, `3`, `5`, `10`, `15` phút).
  - Form nhập cấu hình `.env` trực tiếp trên giao diện, nút **Gửi tin test Telegram**, **Kiểm tra ngay**, **Xem log**, **Hướng dẫn (Help)** và **Khởi động cùng macOS** (`SMAppService`).
- **LaunchAgent tiết kiệm tài nguyên (`install.sh`):** Chạy nền với `ProcessType = Background` và `LowPriorityIO = true`.
