# MoneyFlow V1

| Phase | Phạm vi | Điều kiện nghiệm thu |
| --- | --- | --- |
| 0 | Monorepo, Android, CI và thiết kế | Build và CI thành công |
| 1 | Sổ, nguồn tiền, danh mục, giao dịch, ledger | Đối soát VND và kiểm thử bất biến |
| 2 | Công nợ, thẻ, trả góp | Dư nợ đối soát với nguồn tiền |
| 3 | Worker, Neon, xác thực và đồng bộ | Hai thiết bị, retry, xung đột và khôi phục |
| 4 | Ngân sách, tài sản, tiết kiệm và định kỳ | Các nghiệp vụ mới đối soát với báo cáo |
| 5 | Báo cáo, nhập xuất, sao lưu và UX | Đối soát ledger và nghiệm thu giao diện |
| 6 | Bảo mật, widget, E2E, APK và AAB | Cài đặt và sử dụng trên Android |

Gate 0 đã đạt build Android, kiểm tra API và bảo mật trên CI. Gate 1 đã đạt fixture tài chính VND trên SQLite và PostgreSQL. Phase 3 đã triển khai Neon và Worker, với nghiệm thu OTP thật và đồng bộ hai thiết bị còn mở. Phase 6 đã tạo APK và AAB nghiệm thu ARM64 và đạt bài thử ghi chi ngoại tuyến trên emulator. Tiến độ theo gate, trạng thái từng module và các phép thử còn mở nằm trong [PROJECT_STATUS](PROJECT_STATUS.md).
