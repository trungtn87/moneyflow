# Nghiệm thu và đối soát

## Đối soát VND

Fixture [vietnam-ledger.json](../packages/contracts/fixtures/vietnam-ledger.json) được chạy trên SQLite và qua REST với PostgreSQL thật.

| Chỉ tiêu | Mong đợi | SQLite | PostgreSQL |
| --- | ---: | ---: | ---: |
| Tổng tiền | 35.400.000 | 35.400.000 | 35.400.000 |
| Phải thu | 2.000.000 | 2.000.000 | 2.000.000 |
| Phải trả | 8.000.000 | 8.000.000 | 8.000.000 |
| Tài sản ròng | 29.400.000 | 29.400.000 | 29.400.000 |
| Thu nhập | 10.100.000 | 10.100.000 | 10.100.000 |
| Chi tiêu | 700.000 | 700.000 | 700.000 |

## Phép thử bổ sung

| Kịch bản | Bằng chứng |
| --- | --- |
| Thẻ tín dụng, trả dư nợ, hoàn tiền, đảo qua tháng và năm, chuyển liên sổ, chia danh mục, định giá, mua bán một phần và lãi lỗ đã thực hiện | Flutter SQLite unit tests |
| Thử ghi bút toán thiếu cân bằng và truy cập chéo user hoặc book | PostgreSQL integration tests |
| Chuyển liên sổ hợp lệ, retry sau commit, xung đột hai phiên thiết bị, bản thay thế có hiệu lực và thu hồi phiên | REST chạy với PostgreSQL trong CI và qua HTTPS với Worker QA kết nối nhánh Neon QA |
| Retry lịch cuối tháng và replay có trang | Flutter SQLite unit tests |
| Sao lưu mã hóa, checksum, sai mật khẩu, khôi phục rollback và nhập CSV trùng | Flutter unit tests |
| Lịch trả góp theo khoản mua, chia đều gốc, làm tròn lãi và thanh toán thẻ | Flutter unit test |
| Ngân sách theo danh mục, tiến độ và kỳ trước | Flutter widget test |
| Drill-down thu/chi và tài sản ròng theo ledger, hoàn tiền tạo chi âm | Flutter SQLite test |
| Dự báo hoàn tiền mặt và thanh toán thẻ ghi nhận đúng dấu, không tính hai lần | Flutter unit test |
| Loại khoản nợ đã tất toán khỏi danh sách nhắc hạn | Flutter SQLite test |
| Hợp nhất file vào sổ hiện có, bỏ dữ liệu trùng và rollback khi xung đột | Flutter SQLite test |
| Báo cáo theo tháng và drill-down tháng cuối với 3.636 giao dịch trong 36 tháng | SQLite trong bộ nhớ trên máy build. Hai truy vấn mất 9 ms trong một lượt kiểm thử. |
| Nhắc hạn hệ điều hành, sinh trắc học và widget launcher | Cần kiểm thử trên Android |
| Xác thực email thật và đồng bộ hai ứng dụng Android qua Worker chính | Cần nghiệm thu |
| Ghi chi tiêu 3–5 giây, kiểm thử dữ liệu nhiều năm | Cần đo với thiết bị chạy APK |
