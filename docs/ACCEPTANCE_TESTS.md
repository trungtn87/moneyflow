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
| Nâng PostgreSQL từ migration 003 lên 004 khi đã có giao dịch | PostgreSQL 17.12 xác nhận dữ liệu giao dịch, hai bút toán và số dư giữ nguyên |
| Chuyển liên sổ hợp lệ, retry sau commit, xung đột hai phiên thiết bị, bản thay thế có hiệu lực và thu hồi phiên | REST chạy với PostgreSQL trong CI và qua HTTPS với Worker QA kết nối nhánh Neon QA |
| Retry lịch cuối tháng và replay có trang | Flutter SQLite unit tests |
| Sao lưu mã hóa, checksum, sai mật khẩu, khôi phục rollback và nhập CSV trùng | Flutter unit tests |
| Lịch trả góp theo khoản mua, chia đều gốc, làm tròn lãi và thanh toán thẻ | Flutter unit test |
| Ngân sách theo danh mục, tiến độ và kỳ trước | Flutter widget test |
| Drill-down thu/chi và tài sản ròng theo ledger, hoàn tiền tạo chi âm | Flutter SQLite test |
| Dự báo hoàn tiền mặt và thanh toán thẻ ghi nhận đúng dấu, không tính hai lần | Flutter unit test |
| Loại khoản nợ đã tất toán khỏi danh sách nhắc hạn | Flutter SQLite test |
| Tạo sổ trên màn hình 320 × 640, rồi cập nhật số dư 5.000.000 ₫ và 4.500.000 ₫ sau hai lần ghi | Flutter widget test với SQLite |
| Tạo sổ, mở nguồn tiền 5.000.000 ₫ và ghi khoản chi 500.000 ₫ khi thiết bị ở chế độ máy bay | PASS trên AOSP ATD API 36, bản debug. [Kết quả CI](https://github.com/trungtn87/moneyflow/actions/runs/46605235971/job/142496236758) |
| Hợp nhất file vào sổ hiện có, bỏ dữ liệu trùng và rollback khi xung đột | Flutter SQLite test |
| Báo cáo theo tháng và drill-down tháng cuối với 3.636 giao dịch trong 36 tháng | SQLite trong bộ nhớ trên máy build. Hai truy vấn mất 9 ms trong một lượt kiểm thử. |
| Nhắc hạn hệ điều hành, sinh trắc học và widget launcher | Cần kiểm thử trên Android |
| Xác thực email thật và đồng bộ hai ứng dụng Android qua Worker chính | Cần nghiệm thu |
| Ghi chi tiêu 3–5 giây, kiểm thử dữ liệu nhiều năm | Cần đo với thiết bị chạy APK |

## Kịch bản nghiệm thu trên Android

1. Trên thiết bị ARM64 mới cài APK QA, bật chế độ máy bay. Tạo sổ, mở nguồn tiền 5.000.000 ₫ và ghi khoản chi 500.000 ₫. Đóng hẳn rồi mở lại ứng dụng. Số dư còn 4.500.000 ₫ và danh sách chỉ có một khoản chi.
2. Bật mạng, liên kết sổ với email thử nghiệm và mở phiên cùng email trên thiết bị thứ hai. Kiểm tra sổ, lịch sử và sáu chỉ tiêu đối soát. Sửa cùng một giao dịch từ hai thiết bị, giữ thay đổi xung đột và kiểm tra số dư sau khi người dùng chọn bản áp dụng.
3. Ngắt mạng quanh lúc gửi một batch rồi đóng ứng dụng. Bật mạng và mở lại. Kiểm tra outbox được xác nhận, mỗi giao dịch xuất hiện một lần và hai thiết bị có cùng số dư. Thu hồi phiên thiết bị thứ hai, thử đồng bộ lại rồi đăng nhập lại bằng OTP.
4. Trên Android, bật PIN và sinh trắc học rồi đưa app vào nền qua thời gian tự khóa. Kiểm tra yêu cầu mở khóa, từ chối PIN sai và xác thực bằng hệ điều hành. Thêm widget vào launcher, kiểm tra hai liên kết nhập nhanh và chế độ ẩn tiền. Lập một khoản đến hạn, thử thông báo trước và sau khi tất toán.
5. Xuất CSV và XLSX, mở file bằng công cụ đọc tương ứng và so sánh số tiền với báo cáo. Nhập một CSV đã xem trước hai lần và kiểm tra phát hiện trùng. Thử khôi phục bản sao lưu hợp lệ vào sổ có dữ liệu, sau đó thử file lỗi và đối soát dữ liệu sau lỗi.
