# Tiến độ triển khai

| Gate | Trạng thái | Bằng chứng hoặc phần cần nghiệm thu |
| --- | --- | --- |
| 0 · Nền tảng | PASS | Build APK/AAB ARM64, Android offline E2E, API và bảo mật đã PASS. [GitHub Actions](https://github.com/trungtn87/moneyflow/actions/runs/46605235971) |
| 1 · Sổ cái | PASS | Kịch bản VND 10 nghiệp vụ đạt cả 6 số tổng trên SQLite và PostgreSQL. Kiểm tra thêm số dư, thẻ, hoàn tiền, chia danh mục và đảo bút toán tại kỳ gốc. |
| 2 · Công nợ | BLOCKED | Dư nợ gốc, nguồn tiền và ledger đối soát. Kiểm thử chia gốc và lãi theo kỳ đã qua. Lịch trả góp theo từng khoản mua thẻ đã kiểm tra ở mức ledger. Cần thử các luồng thẻ và nhắc hạn trên Android. |
| 3 · Cloud | BLOCKED | Worker và Neon QA đã có giao thức 2. Cần OTP thật, đồng bộ và khôi phục trên Android trước khi phát hành production. |
| 4 · Kế hoạch | BLOCKED | Có ngân sách, mục tiêu, hồ sơ tài sản và định kỳ; kiểm thử retry lịch cuối tháng và replay đạt. Cần nghiệm thu toàn bộ luồng kế hoạch. |
| 5 · Báo cáo và UX | BLOCKED | Khớp số tổng ledger với dữ liệu 36 tháng trên SQLite. Drill-down, sao lưu, khôi phục và ảnh render Flutter đã qua kiểm thử. Cần đo thao tác nhập nhanh, thao tác file và hiệu năng trên thiết bị. |
| 6 · Phát hành | BLOCKED | APK và AAB đã ký QA. E2E bản debug đã PASS trên Android AOSP ở chế độ máy bay với số dư 4.500.000 ₫ sau khi ghi chi. Cần nghiệm thu APK ARM64, widget, PIN, sinh trắc học và thông báo trên thiết bị, sau đó dùng khóa upload của Owner khi phát hành. [Kết quả Android](https://github.com/trungtn87/moneyflow/actions/runs/46605235971/job/142496236758) |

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
| M01 · Sổ tài chính | PASS | Luồng tạo sổ cá nhân, ghi chép offline và chuyển liên sổ đã qua kiểm thử. |
| M02 · Nguồn tiền | PASS | Đối soát nguồn tiền, số dư đầu kỳ và chuyển tiền qua ledger. |
| M03 · Giao dịch | PASS | Fixture VND, chia danh mục, hoàn tiền, sửa và đảo bút toán qua kỳ đã qua kiểm thử. |
| M04 · Công nợ | BLOCKED | Dư nợ, thu hồi, trả gốc/lãi và loại công nợ đã tất toán khỏi danh sách nhắc đã thử. Cần xác nhận lịch và nhắc hạn Android. |
| M05 · Thẻ và trả góp | BLOCKED | Đã thử lịch từng khoản mua và thanh toán gốc không tính chi hai lần. Cần thử luồng thẻ Android và hoàn thiện theo dõi từng kỳ đã thanh toán. |
| M06 · Ngân sách | PASS | Widget test xác nhận chi tiêu theo danh mục, ngưỡng tiến độ và số chi kỳ trước. |
| M07 · Tiết kiệm và tài sản | BLOCKED | Mua bán một phần, định giá và lãi đã thử. Cần nghiệm thu mục tiêu tiết kiệm trên thiết bị. |
| M08 · Định kỳ và lịch | BLOCKED | Cuối tháng, tạo đồng thời và retry SQLite đã thử. Cần thử thông báo định kỳ trên thiết bị. |
| M09 · Báo cáo | BLOCKED | Đã đối soát báo cáo, drill-down và bộ dữ liệu 3.636 giao dịch trên SQLite. Cần nghiệm thu hiệu năng và tương tác trên thiết bị. |
| M10 · Sao lưu và trao đổi dữ liệu | BLOCKED | Đã thử mã hóa, checksum, khôi phục vào sổ hiện có, rollback xung đột và CSV trùng. Cần thử trình chọn và xuất file CSV/XLSX trên Android. |
| M11 · Widget Android | BLOCKED | Widget đã được đóng gói. Cần thử hiển thị và liên kết ghi nhanh trên launcher Android. |

## Bản Android nghiệm thu

### Issue #3

- Owner đã chọn Android applicationId `vn.tnt.moneyflow`. Bản đầu đặt versionCode `3`. Icon được dựng theo mô tả nền xanh ngọc và chữ M trắng, với PNG 1024, bảy mật độ, Adaptive Icon và monochrome.
- Bài kiểm thử file sao lưu mã hóa đã chuyển sổ từ một cơ sở dữ liệu SQLCipher sang cơ sở dữ liệu có khóa riêng. Đã đối soát bút toán, tiền mặt, công nợ, ngày đến hạn, ngân sách, quy tắc định kỳ và xác nhận các tùy chọn thiết bị cần thiết lập lại.
- Cả bốn job CI đạt với package mới, gồm APK ARM64 ký QA và luồng offline trên emulator AOSP. [GitHub Actions](https://github.com/trungtn87/moneyflow/actions/runs/46708237976)
- Chứng thư ký chính thức RSA 4096 đã được cố định trong `apps/mobile/android/release-signer.sha256`. Đã xác minh mở được bản sao keystore mã hóa. APK phân phối và nghiệm thu cài đè trên thiết bị vẫn đang chờ.

Build cá nhân 2 từ commit `fbaa3a6` đã qua Flutter analyze và 22 kiểm thử Flutter, gồm Cài đặt, sao lưu mã hóa và khôi phục. APK và AAB ARM64 đã được đóng gói, kiểm tra chữ ký, checksum và manifest. Cả hai gói bỏ quyền Internet. APK dùng cùng chứng thư với APK QA tải từ workspace.

### Hồ sơ bản QA trước

Mã đóng gói tại commit `884c04a`. APK và AAB dành cho ARM64 và cùng ký bằng chứng thư tự ký MoneyFlow QA. Android tối thiểu API 24 và target API 36. Đã kiểm tra chữ ký, checksum, cấu trúc AAB bằng bundletool và căn chỉnh thư viện native cho trang nhớ 16 KiB. Bộ ảnh gồm bốn màn hình render từ Flutter với dữ liệu tổng hợp riêng cho kiểm thử.

Flutter analyze và 21 kiểm thử Flutter qua. Tác vụ riêng kết xuất bốn ảnh cũng qua. Hai backend unit tests, kiểm thử migration có dữ liệu và kịch bản REST/PostgreSQL tích hợp qua. Gitleaks và npm audit qua. Bản tải từ CI dùng chứng thư riêng cho lượt chạy. [Artifact CI](https://github.com/trungtn87/moneyflow/actions/runs/46605235971/artifacts/15465927535) · [PR #1](https://github.com/trungtn87/moneyflow/pull/1/checks)

## Nâng cấp Issue #2 đang nghiệm thu

Công nợ có màn hình danh sách, chi tiết, soạn điều khoản và ghi thanh toán toàn trang. Sửa opening dùng batch đảo/thay thế, giữ lịch sử. Điều khoản, kỳ dự kiến, gốc/lãi thực trả, nhắc hạn và Tổng quan đọc từ SQLite. Cloud dùng endpoint HTTPS tùy chọn và migration Neon 005. Gate Công nợ giữ trạng thái **BLOCKED** cho tới khi Owner nghiệm thu Android và đồng bộ.

| Hạng mục | Kết quả ghi nhận |
| --- | --- |
| Nghiệp vụ opening, số dư và backup mã hóa | PASS · Flutter SQLite, fixture tổng hợp |
| Suy lãi, lịch ngân hàng, trả góp, gia hạn và vay lại | PASS · Flutter |
| Kiểm tra ledger, rollback batch, retry và conflict | PASS · API với PostgreSQL 17 cô lập |
| Form 320 dp có bàn phím, lọc sổ, ẩn tiền, tối và Tổng quan | PASS · Flutter widget |
| Replay và retry SQLite → API trên Neon QA | PASS · database QA riêng, 11 mutation và pull qua phiên thứ hai |
| Sao lưu và phục hồi PostgreSQL | PASS · pg_dump và pg_restore trên database tổng hợp |
| Android thật, yêu cầu/từ chối quyền và thông báo màn hình khóa | NOT TESTED |
| Luồng OTP và đồng bộ từ hai Android qua Worker QA | NOT TESTED |


## P0 · Khôi phục Neon Cloud Sync

| Hạng mục | Kết quả đã quan sát |
| --- | --- |
| Nâng SQLite v1 có dữ liệu, sao lưu SQLCipher và push lại sau khi mất phản hồi | PASS · Kiểm thử Flutter với dữ liệu tổng hợp, SQLite trên đĩa và HTTP được mô phỏng |
| Tải lại sau pull gián đoạn, khôi phục sổ mới và đối soát số tiền, công nợ | PASS · Kiểm thử Flutter với HTTP được mô phỏng |
| PostgreSQL 17 cục bộ, revision cạnh tranh, retry, cách ly tài khoản, batch Công nợ | PASS · Bộ kiểm thử tích hợp REST và kiểm thử migration trên cơ sở dữ liệu riêng |
| Migration 005 trên Neon QA hiện có | PASS · Nhánh dự phòng `qa-pre-sync-migration-005`. Trước và sau migration có 46 sự kiện, 28 giao dịch. Role QA gọi được hàm push, bị từ chối quyền đọc ledger và gọi hàm nội bộ. |
| REST qua Worker HTTPS và Neon QA | PASS · Hai bài tích hợp dùng phiên QA, gồm retry, phân trang, đối soát số dư, xung đột, thu hồi phiên và batch Công nợ. |
| Worker QA và OTP sai | PASS · `/ready` trả protocol 2, API yêu cầu phiên và từ chối mã OTP sai |
| Android mới khôi phục từ Neon, OTP email thật, gián đoạn mạng giữa hai thiết bị và cài đè bằng khóa chính thức | NOT TESTED |
| APK phát hành, kiểm tra bản đang cài và triển khai production | BLOCKED · Chờ nghiệm thu Android, phiên OTP thật và cấu hình ký trong môi trường Owner |

## Issue #8 · Thu gọn app cá nhân

PR #9 đang ở nhánh nghiệm thu: bỏ lối vào ngân sách, tiết kiệm, định kỳ và dự báo, bỏ đăng ký widget, giữ nhắc hạn công nợ, một sổ mặc định cho dữ liệu mới, giữ dữ liệu nhiều sổ/thẻ cũ để đối soát và thanh toán. Không thay đổi schema, ID hay khóa ký. Kiểm thử CI và nâng cấp Android thực tế chưa được xác nhận; không thay đổi Gate.

## Issues #8, #10, #11 · MoneyFlow cá nhân 1.0.5 (8)

PR #12: thu gọn Tổng quan và Cài đặt, bỏ giao diện nhập/xuất file, ghi chép ba loại chính, quản lý danh mục thu/chi, ẩn/hiện và xóa nguồn tiền/tài sản chưa phát sinh giao dịch. Giữ dữ liệu và khả năng replay cũ; không xóa sổ cái. Với số dư đầu kỳ nhập nhầm, xác nhận điều chỉnh về 0 và ẩn, giữ nguyên lịch sử. Danh mục đã phát sinh chỉ đổi biểu tượng hoặc ẩn/hiện, không đổi tên để tránh đổi ý nghĩa lịch sử.

- Migration PostgreSQL 006 dùng tombstone qua envelope account hiện có, ngăn khôi phục trái phép và ghi giao dịch vào tài khoản đã xóa. Chưa áp dụng trên Neon QA/production.
- API PostgreSQL và security PASS tại commit b8dd583 (run 46812314377). Dart formatter đã sửa theo output CI; cần xác nhận toàn bộ CI ở HEAD mới, Android thật, OTP/khôi phục dữ liệu trên QA và ký APK trước phát hành.
- Trạng thái nghiệm thu và phát hành: BLOCKED; không đóng issue khi chưa đạt kiểm thử.

## Nhánh tích hợp TNT.Hub

Phạm vi kiểm thử cục bộ gồm quyền monitoring riêng, readiness và phản hồi khi driver lỗi. Trạng thái production của endpoint chờ merge, cấu hình và xác minh trên Worker.
