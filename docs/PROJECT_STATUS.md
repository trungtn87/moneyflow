# Tiến độ triển khai

| Gate | Trạng thái | Bằng chứng hoặc phần cần nghiệm thu |
| --- | --- | --- |
| 0 · Nền tảng | BLOCKED | Monorepo, tài liệu, thiết lập CI và kiểm tra local đã có. Build Android và lượt GitHub Actions đang được xác minh. |
| 1 · Sổ cái | PASS | Kịch bản VND 10 nghiệp vụ đạt cả 6 số tổng trên SQLite và PostgreSQL. Kiểm tra thêm số dư, thẻ, hoàn tiền, chia danh mục và đảo bút toán tại kỳ gốc. |
| 2 · Công nợ | BLOCKED | Dư nợ gốc, nguồn tiền và ledger đối soát. Cần nghiệm thu kỳ trả góp, hồ sơ sao kê và nhắc hạn trên Android. |
| 3 · Cloud | BLOCKED | Migration trên Neon đã áp dụng. Worker trả 200 ở health/readiness và 401 khi test thiếu phiên hoặc OTP sai. REST với PostgreSQL thật đã thử retry, revision, cursor, thu hồi và cô lập tài nguyên. Cần email thật và hai thiết bị qua API đã triển khai. |
| 4 · Kế hoạch | BLOCKED | Có ngân sách, mục tiêu, hồ sơ tài sản và định kỳ; kiểm thử retry lịch cuối tháng và replay đạt. Cần nghiệm thu toàn bộ luồng kế hoạch. |
| 5 · Báo cáo và UX | BLOCKED | Số tổng và sao lưu/khôi phục đã kiểm tra tự động. Cần xác nhận thao tác nhập nhanh, các báo cáo trên thiết bị và hiệu năng với dữ liệu dài hạn. |
| 6 · Phát hành | BLOCKED | Có mã widget, PIN, sinh trắc học, ký Android và bài test thiết bị. Cần artifact xác minh và chạy trên Android. |

## Giới hạn đã biết

- Nghiệp vụ v1 ghi VND. Trình bày tài sản ngoại tệ hoặc đầu tư dùng giá trị quy đổi VND do người dùng nhập.
- Hồ sơ thẻ có sao kê thủ công. Lịch trả góp chủ yếu dựa trên gốc, lãi suất theo điểm cơ bản và ngày kỳ đầu.
- Số lượng tài sản lưu trong hồ sơ. Khi mua hoặc bán một phần, người dùng nhập giá vốn VND và cập nhật số lượng hồ sơ nếu cần.
- Dự báo 7, 30 và 90 ngày dựa trên các khoản định kỳ được cấu hình.
- Tự động ghi định kỳ khi mở app hoặc app quay lại foreground. Các thông báo đến hạn dùng scheduler hệ điều hành.
- Khôi phục file yêu cầu dữ liệu trống. CSV nhập thu nhập và chi tiêu. Dữ liệu sao lưu giữ sổ cái, kế hoạch và lịch sử ghi sổ.
