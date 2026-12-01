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
| Ghi chi tiêu 3–5 giây, kiểm thử dữ liệu nhiều năm | Cần đo với thiết bị chạy APK |

## Kịch bản nghiệm thu trên Android

1. Trên thiết bị ARM64 mới cài APK QA, bật chế độ máy bay. Tạo sổ, mở nguồn tiền 5.000.000 ₫ và ghi khoản chi 500.000 ₫. Đóng hẳn rồi mở lại ứng dụng. Số dư còn 4.500.000 ₫ và danh sách chỉ có một khoản chi.
2. Mở Cài đặt ở chế độ máy bay, kiểm tra chức năng sao lưu mã hóa và khôi phục từ file.
3. Trên Android, bật PIN và sinh trắc học rồi đưa app vào nền qua thời gian tự khóa. Kiểm tra yêu cầu mở khóa, từ chối PIN sai và xác thực bằng hệ điều hành. Thêm widget vào launcher, kiểm tra hai liên kết nhập nhanh và chế độ ẩn tiền. Lập một khoản đến hạn, thử thông báo trước và sau khi tất toán.
4. Xuất CSV và XLSX, mở file bằng công cụ đọc tương ứng và so sánh số tiền với báo cáo. Nhập một CSV đã xem trước hai lần và kiểm tra phát hiện trùng. Thử khôi phục bản sao lưu hợp lệ vào sổ có dữ liệu, sau đó thử file lỗi và đối soát dữ liệu sau lỗi.

## Issue #2 · Công nợ

- `apps/mobile/test/debt_test.dart` kiểm tra fixture 500 triệu, 7 kỳ, 521 triệu; suy ngược 7,20%/năm theo kỳ và 7,30%/năm theo 30 ngày ACT/365; ACT/360, cuối tháng, năm nhuận, thay đổi lãi suất và dư gốc; sửa opening nhiều lần; thanh toán, hủy, gia hạn, vay lại; SQLite v1 → v2 và backup mã hóa.
- `apps/mobile/test/debt_widget_test.dart` kiểm tra lọc sổ, prefill gốc, định dạng VND, lưu khi có bàn phím giả lập ở 320 dp với chữ lớn, tải lại chi tiết, date picker, tùy chọn lãi, ẩn tiền và theme tối.
- `apps/mobile/integration_test/offline_entry_test.dart` kiểm tra ghi chi, thêm/sửa khoản nợ và đối chiếu danh sách thông báo Android khi đổi hạn, tạo lại lịch và tất toán ở chế độ máy bay.
- `apps/api/src/postgres.integration.test.ts` kiểm tra xung đột hai phiên, rollback khi metadata lỗi, retry cùng UUID và kéo đúng một sự kiện nguyên tử. `tests/migration-upgrade.test.mjs` nâng ledger có dữ liệu từ migration 003 qua 005.
- Trên Android, xác nhận quyền thông báo được cấp hoặc bị từ chối. Đặt một kỳ lãi và ngày đáo hạn, thử tùy chọn 1/3/7 và 7/15/30 ngày, tắt thông báo, đổi hạn, trả đủ, khởi động lại, kiểm tra trùng lặp và nội dung màn hình khóa. Giờ nhắc phụ thuộc quyền và lịch chạy của hệ điều hành.
