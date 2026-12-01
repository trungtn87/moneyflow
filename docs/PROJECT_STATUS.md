# Tiến độ triển khai

| Gate | Trạng thái | Bằng chứng hoặc phần cần nghiệm thu |
| --- | --- | --- |
| 0 · Nền tảng | PASS | Build APK/AAB ARM64, API và bảo mật đã PASS trên [GitHub Actions](https://github.com/trungtn87/moneyflow/actions/runs/46586083402). |
| 1 · Sổ cái | PASS | Kịch bản VND 10 nghiệp vụ đạt cả 6 số tổng trên SQLite và PostgreSQL. Kiểm tra thêm số dư, thẻ, hoàn tiền, chia danh mục và đảo bút toán tại kỳ gốc. |
| 2 · Công nợ | BLOCKED | Dư nợ gốc, nguồn tiền và ledger đối soát. Kiểm thử chia gốc và lãi theo kỳ đã qua. Lịch trả góp theo từng khoản mua thẻ đã kiểm tra ở mức ledger. Cần thử các luồng thẻ và nhắc hạn trên Android. |
| 3 · Cloud | BLOCKED | Migration trên Neon đã áp dụng. Worker trả 200 ở health/readiness và 401 khi test thiếu phiên hoặc OTP sai. REST với PostgreSQL cục bộ và Worker QA kết nối Neon đã thử retry, revision, cursor, thu hồi và cô lập tài nguyên bằng phiên tổng hợp. Cần email thật và hai app Android qua Worker chính. |
| 4 · Kế hoạch | BLOCKED | Có ngân sách, mục tiêu, hồ sơ tài sản và định kỳ; kiểm thử retry lịch cuối tháng và replay đạt. Cần nghiệm thu toàn bộ luồng kế hoạch. |
| 5 · Báo cáo và UX | BLOCKED | Khớp số tổng ledger với dữ liệu 36 tháng trên SQLite. Drill-down, sao lưu, khôi phục và ảnh render Flutter đã qua kiểm thử. Cần đo thao tác nhập nhanh, thao tác file và hiệu năng trên thiết bị. |
| 6 · Phát hành | BLOCKED | APK và AAB đã ký QA. [AOSP ATD đã khởi động và cài APK debug](https://github.com/trungtn87/moneyflow/actions/runs/46597833940/job/142471422688). [Lượt sau xác nhận AOSP ATD không có dịch vụ điện thoại](https://github.com/trungtn87/moneyflow/actions/runs/46600429370/job/142480130549). Workflow dùng chế độ máy bay và tắt Wi-Fi để chạy bài thử ngoại tuyến. Cần nghiệm thu widget, PIN, sinh trắc học và thông báo trên thiết bị, sau đó dùng khóa upload của Owner khi phát hành. |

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
| M01 · Sổ tài chính | BLOCKED | Sổ offline và chuyển liên sổ đã thử. Cần xác thực email thật, gắn dữ liệu offline và khôi phục trên thiết bị mới qua Worker chính. |
| M02 · Nguồn tiền | PASS | Đối soát nguồn tiền, số dư đầu kỳ và chuyển tiền qua ledger. |
| M03 · Giao dịch | PASS | Fixture VND, chia danh mục, hoàn tiền, sửa và đảo bút toán qua kỳ đã qua kiểm thử. |
| M04 · Công nợ | BLOCKED | Dư nợ, thu hồi, trả gốc/lãi và loại công nợ đã tất toán khỏi danh sách nhắc đã thử. Cần xác nhận lịch và nhắc hạn Android. |
| M05 · Thẻ và trả góp | BLOCKED | Đã thử lịch từng khoản mua và thanh toán gốc không tính chi hai lần. Cần thử luồng thẻ Android và hoàn thiện theo dõi từng kỳ đã thanh toán. |
| M06 · Ngân sách | PASS | Widget test xác nhận chi tiêu theo danh mục, ngưỡng tiến độ và số chi kỳ trước. |
| M07 · Tiết kiệm và tài sản | BLOCKED | Mua bán một phần, định giá và lãi đã thử. Cần nghiệm thu mục tiêu tiết kiệm trên thiết bị. |
| M08 · Định kỳ và lịch | BLOCKED | Cuối tháng, tạo đồng thời và retry SQLite đã thử. Cần thử thông báo và đồng bộ định kỳ trên thiết bị. |
| M09 · Báo cáo | BLOCKED | Đã đối soát báo cáo, drill-down và bộ dữ liệu 3.636 giao dịch trên SQLite. Cần nghiệm thu hiệu năng và tương tác trên thiết bị. |
| M10 · Sao lưu và trao đổi dữ liệu | BLOCKED | Đã thử mã hóa, checksum, khôi phục vào sổ hiện có, rollback xung đột và CSV trùng. Cần thử trình chọn và xuất file CSV/XLSX trên Android. |
| M11 · Widget Android | BLOCKED | Widget đã được đóng gói. Cần thử hiển thị và liên kết ghi nhanh trên launcher Android. |

## Bản Android nghiệm thu

Mã đóng gói tại commit `8772ec5`. APK và AAB dành cho ARM64 và cùng ký bằng chứng thư tự ký MoneyFlow QA. Android tối thiểu API 24 và target API 36. Đã kiểm tra chữ ký, checksum, cấu trúc AAB bằng bundletool và căn chỉnh thư viện native cho trang nhớ 16 KiB. Bộ ảnh gồm bốn màn hình render từ Flutter với dữ liệu tổng hợp riêng cho kiểm thử.

Flutter analyze và 20 kiểm thử Flutter qua. Tác vụ riêng kết xuất bốn ảnh cũng qua. Hai backend unit tests và kịch bản REST/PostgreSQL tích hợp qua. Gitleaks và npm audit qua. Bản Android từ CI được giữ trong thời hạn lưu artifact trên GitHub. Xem các lượt CI của [PR #1](https://github.com/trungtn87/moneyflow/pull/1/checks).
