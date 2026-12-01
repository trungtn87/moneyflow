# Tiến độ triển khai

| Gate | Trạng thái | Bằng chứng hoặc phần cần nghiệm thu |
| --- | --- | --- |
| 0 · Nền tảng | PASS | Build APK/AAB ARM64, API và bảo mật đã PASS trên [GitHub Actions](https://github.com/trungtn87/moneyflow/actions/runs/46586083402). |
| 1 · Sổ cái | PASS | Kịch bản VND 10 nghiệp vụ đạt cả 6 số tổng trên SQLite và PostgreSQL. Kiểm tra thêm số dư, thẻ, hoàn tiền, chia danh mục và đảo bút toán tại kỳ gốc. |
| 2 · Công nợ | BLOCKED | Dư nợ gốc, nguồn tiền và ledger đối soát. Kiểm thử chia gốc và lãi theo kỳ đã qua. Lịch trả góp theo từng khoản mua thẻ đã kiểm tra ở mức ledger. Cần thử các luồng thẻ và nhắc hạn trên Android. |
| 3 · Cloud | BLOCKED | Migration trên Neon đã áp dụng. Worker trả 200 ở health/readiness và 401 khi test thiếu phiên hoặc OTP sai. REST với PostgreSQL thật đã thử retry, revision, cursor, thu hồi và cô lập tài nguyên. Cần email thật và hai thiết bị qua API đã triển khai. |
| 4 · Kế hoạch | BLOCKED | Có ngân sách, mục tiêu, hồ sơ tài sản và định kỳ; kiểm thử retry lịch cuối tháng và replay đạt. Cần nghiệm thu toàn bộ luồng kế hoạch. |
| 5 · Báo cáo và UX | BLOCKED | Khớp số tổng ledger. Drill-down thu, chi và tài sản ròng, sao lưu, khôi phục và ảnh render Flutter đã qua kiểm thử. Cần đo thao tác nhập nhanh, thao tác file và hiệu năng trên thiết bị với dữ liệu dài hạn. |
| 6 · Phát hành | BLOCKED | APK và AAB đã ký bằng khóa QA và có bản do CI tạo. Emulator Google APIs hết 600 giây mà hệ điều hành chưa khởi động. Đã đổi sang ảnh AOSP ATD cho bài thử offline. Cần thử widget, PIN, sinh trắc học và thông báo trên Android, và dùng khóa upload của Owner khi phát hành. |

## Giới hạn đã biết

- Nghiệp vụ v1 ghi VND. Trình bày tài sản ngoại tệ hoặc đầu tư dùng giá trị quy đổi VND do người dùng nhập.
- Hồ sơ thẻ có sao kê thủ công. Lịch trả góp cho công nợ dựa trên gốc, lãi suất theo điểm cơ bản và ngày kỳ đầu. Mỗi khoản mua bằng thẻ có thể có lịch gốc và lãi dự kiến riêng. Trạng thái thanh toán ghi nhận ở cấp dư nợ thẻ, chưa phân bổ thanh toán cho từng kỳ.
- Số lượng tài sản dùng số nguyên theo đơn vị 10⁻⁸. Khi bán một phần, người dùng nhập giá vốn VND cho phần đã bán.
- Dự báo 7, 30 và 90 ngày dựa trên các khoản định kỳ được cấu hình.
- Tự động ghi định kỳ khi mở app hoặc app quay lại foreground. Các thông báo đến hạn dùng scheduler hệ điều hành.
- Khôi phục file hợp nhất lịch sử tương thích và rollback khi có xung đột. CSV nhập thu nhập và chi tiêu. Dữ liệu sao lưu giữ sổ cái, kế hoạch và lịch sử ghi sổ.

## Nghiệm thu từng module

| Module | Trạng thái | Bằng chứng hoặc phần còn lại |
| --- | --- | --- |
| M01 · Sổ tài chính | BLOCKED | Sổ offline và chuyển liên sổ đã thử. Cần xác thực email thật, gắn dữ liệu offline và khôi phục trên thiết bị mới. |
| M02 · Nguồn tiền | PASS | Đối soát nguồn tiền, số dư đầu kỳ và chuyển tiền qua ledger. |
| M03 · Giao dịch | PASS | Fixture VND, chia danh mục, hoàn tiền, sửa và đảo bút toán qua kỳ đã qua kiểm thử. |
| M04 · Công nợ | BLOCKED | Dư nợ, thu hồi, trả gốc/lãi và lịch tính gốc/lãi đã thử. Cần xác nhận nhắc hạn Android. |
| M05 · Thẻ và trả góp | BLOCKED | Đã thử lịch từng khoản mua và thanh toán gốc không tính chi hai lần. Cần thử luồng thẻ Android và hoàn thiện theo dõi từng kỳ đã thanh toán. |
| M06 · Ngân sách | PASS | Widget test xác nhận chi tiêu theo danh mục, ngưỡng tiến độ và số chi kỳ trước. |
| M07 · Tiết kiệm và tài sản | BLOCKED | Mua bán một phần, định giá và lãi đã thử. Cần nghiệm thu mục tiêu tiết kiệm trên thiết bị. |
| M08 · Định kỳ và lịch | BLOCKED | Cuối tháng, tạo đồng thời và retry SQLite đã thử. Cần thử thông báo và đồng bộ định kỳ trên thiết bị. |
| M09 · Báo cáo | BLOCKED | Đã đối soát bảng tổng và kết xuất báo cáo. Cần nghiệm thu drill-down và hiệu năng dữ liệu dài hạn. |
| M10 · Sao lưu và trao đổi dữ liệu | BLOCKED | Mã hóa, checksum, khôi phục rollback và CSV trùng đã thử. Cần mở file CSV/XLSX đã xuất trên Android. |
| M11 · Widget Android | BLOCKED | Widget đã được đóng gói. Cần thử hiển thị và liên kết ghi nhanh trên launcher Android. |

## Bản Android nghiệm thu

Mã đóng gói tại commit `2fe4742`. APK và AAB dành cho ARM64 và cùng ký bằng chứng thư MoneyFlow QA. Android tối thiểu API 24 và target API 36. Chữ ký và nội dung ZIP được kiểm tra. Bộ ảnh có bốn màn hình render từ Flutter với dữ liệu tổng hợp riêng cho kiểm thử.

Flutter analyze qua, 16 kiểm thử Flutter qua và tác vụ kết xuất bốn ảnh qua. Hai backend unit tests và kịch bản REST/PostgreSQL tích hợp qua. Gitleaks và npm audit qua. Bản Android từ CI lưu tại [artifact QA](https://github.com/trungtn87/moneyflow/actions/runs/46586083402/artifacts/15457546297). Xem các lượt CI của [PR #1](https://github.com/trungtn87/moneyflow/pull/1/checks).
