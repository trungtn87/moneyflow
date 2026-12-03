# Cài đặt và vận hành

## Android

MoneyFlow hỗ trợ thiết bị Android 7.0 trở lên có ARM64. ApplicationId Android chính thức là `vn.tnt.moneyflow`. Các bản cài đè sau lần phát hành đầu tiên dùng chữ ký và applicationId này. Lưu bản APK phân phối gần nhất cùng versionCode, SHA-256 của APK và SHA-256 chứng thư trong hồ sơ phát hành của Owner. CI chỉ tạo APK trên main, dùng khóa cố định qua hai GitHub Actions secrets `MONEYFLOW_KEYSTORE_BASE64` và `MONEYFLOW_KEYSTORE_PASSWORD`. Không tạo khóa tạm hay lưu khóa trong Git.

Để build từ mã nguồn, dùng Flutter 3.50.1, Dart 3.14, JDK Temurin 21, SDK 35 và 36, build-tools 36.0.0, CMake 3.22.1 và NDK 28.2.13676358. Local Notifications 22.3.3 hỗ trợ compile SDK 36. Dòng 23 yêu cầu compile SDK 37.

```sh
cd apps/mobile
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

### Chuyển từ bản Android cũ

Android cài `vn.moneyflow.moneyflow` và `vn.tnt.moneyflow` thành hai ứng dụng riêng. Nếu có dữ liệu ở bản cũ, mở **Cài đặt → Sao lưu và nhập xuất**, xuất file `.mfbackup` có mật khẩu và lưu ở nơi có thể chọn lại từ app mới. Giữ bản cũ và dữ liệu trong lúc đối soát.

Sau khi cài bản mới, chọn **Khôi phục từ file** trong Cài đặt, mở bản sao lưu bằng mật khẩu và đối chiếu sổ, nguồn tiền, giao dịch, số dư, công nợ và các mục kế hoạch. Quy tắc định kỳ và ngày đến hạn đi theo sổ sao lưu. App mới tạo khóa SQLCipher riêng. Thiết lập lại PIN, sinh trắc học, quyền và tùy chọn thông báo, sau đó gắn widget của app mới. Kiểm tra một thông báo theo lịch và thao tác ghi nhanh từ widget. Khi chưa có bản cũ, bắt đầu trực tiếp với app mới.

### Ký và build APK phát hành

1. Kiểm tra hồ sơ phát hành trước khi chọn khóa. Nếu đã phát hành `vn.tnt.moneyflow`, lấy APK gần nhất và đối chiếu SHA-256 chứng thư với keystore đã dùng. Nếu đây là lần đầu, tạo khóa release một lần trong môi trường do Owner kiểm soát. Dùng alias `moneyflow-release`, RSA 4096, hiệu lực khoảng 50 năm và mật khẩu mạnh từ kho bí mật.
2. Lưu keystore ngoài repo, tạo hai bản sao mã hóa ở hai vị trí độc lập và kiểm tra mỗi bản có thể mở với cùng fingerprint. Quản lý mật khẩu trong kho bí mật của Owner. Giữ keystore và mật khẩu ngoài GitHub, log CI và artifact. Giữ riêng hồ sơ khóa ký APK sideload và khóa upload nếu dùng Play App Signing.
3. Chạy `keytool -list -v -keystore /đường/dẫn/keystore -alias moneyflow-release` để ghi SHA-256 chứng thư vào hồ sơ phát hành. Với bản cập nhật, dùng `apksigner verify --verbose --print-certs previous.apk` và `aapt2 dump badging previous.apk` để đối chiếu signer, applicationId và versionCode của APK đã phân phối. Dừng phát hành nếu thiếu khóa hoặc chứng thư lệch hồ sơ. Tăng build number sau dấu `+` của `version` trong `apps/mobile/pubspec.yaml` cho mọi bản cập nhật theo versionCode thực tế của APK đã phân phối, kể cả APK tách ABI.
4. Nạp `MONEYFLOW_KEYSTORE_FILE`, `MONEYFLOW_KEYSTORE_PASSWORD`, `MONEYFLOW_KEY_ALIAS` và `MONEYFLOW_KEY_PASSWORD` từ môi trường ký của Owner. Script nạp SHA-256 chứng thư chính thức từ `apps/mobile/android/release-signer.sha256` và chuyển cho Gradle qua `MONEYFLOW_RELEASE_CERT_SHA256`. Trỏ `ANDROID_HOME` tới Android SDK. Từ gốc repo, dùng một trong hai lệnh dưới đây.

Bản đầu tiên dùng chứng thư cố định mới có versionCode `6`. Các APK QA cũ dùng chữ ký khác và không cài đè được; sao lưu dữ liệu trước khi chuyển sang bản này.

```sh
bash scripts/build-android-release.sh --first-release
```

Các bản cập nhật dùng APK `vn.tnt.moneyflow` đã phân phối gần nhất làm mốc.

```sh
MONEYFLOW_API_URL=https://moneyflow-api.trungtn87.workers.dev \
  bash scripts/build-android-release.sh /đường/dẫn/previous.apk
```

Bản cloud thêm quyền Internet qua Android manifest dành cho release và cần một endpoint HTTPS. Bỏ biến endpoint để build bản offline. Gradle kiểm tra cấu hình ký và fingerprint. Script xác minh chữ ký, applicationId và ABI `arm64-v8a`, đồng thời bắt buộc tăng versionCode khi có APK trước. APK nằm tại `apps/mobile/build/app/outputs/flutter-apk/app-release.apk`. Lưu log chữ ký và SHA-256 APK cùng hồ sơ phát hành.

### Nghiệm thu cài đè

Trên thiết bị thử ARM64, cài APK trước đó và tạo dữ liệu mẫu gồm sổ, nguồn tiền, giao dịch, công nợ, PIN và lịch nhắc. Bật widget và thông báo nếu đang kiểm thử các tính năng này. Ghi lại số dư, bút toán, dư nợ, ngày đến hạn, trạng thái widget và một lịch nhắc sắp đến. Xuất bản sao lưu mã hóa từ Cài đặt trước khi cập nhật.

Cài APK đã xác minh bằng `adb install -r app-release.apk`. Mở app, nhập PIN đã có và đối soát các giá trị với bản trước. Kiểm tra widget, đường dẫn ghi nhanh, sinh trắc học nếu đã bật và một thông báo thực sự xuất hiện sau giờ hẹn. Ghi phiên bản Android, phiên bản APK trước/sau và kết quả từng mục. Giữ ứng dụng và dữ liệu khi gặp lỗi cài đặt, sau đó kiểm tra package, signer và versionCode. Thực hiện nghiệm thu trên máy Owner sau khi bài thử dữ liệu tổng hợp đạt.

## Worker và Neon

Môi trường QA dùng [Worker moneyflow-api-qa](https://moneyflow-api-qa.trungtn87.workers.dev/ready) với nhánh Neon `qa-moneyflow-v1`. Chạy nghiệm thu QA trước khi áp dụng migration production. Tạo bản sao dữ liệu PostgreSQL hoặc nhánh dự phòng trước khi chạy migration và lưu mốc phục hồi.

Worker `moneyflow-api` truy cập dự án Neon MoneyFlow vùng Singapore bằng HTTP driver. Endpoint đã triển khai được ghi lại tại [moneyflow-api.trungtn87.workers.dev](https://moneyflow-api.trungtn87.workers.dev/health).

1. Chạy `npm ci --prefix apps/api`.
2. Dùng role migration và kết nối trực tiếp TLS trong `MIGRATION_DATABASE_URL` để chạy `node scripts/migrate.mjs`. Mỗi file migration được lưu SHA-256 và áp dụng trong transaction.
3. Tạo role PostgreSQL `moneyflow_runtime` có LOGIN, NOINHERIT, mật khẩu ngẫu nhiên, rồi áp dụng `packages/database/grants.sql`.
4. Bật Managed Better Auth trên nhánh Neon cần dùng và thêm origin Worker vào trusted domains. Kiểm tra cấp phát SMTP và luồng OTP trước khi cho người dùng liên kết.
5. Thêm `DATABASE_URL` runtime và `RATE_KEY` bằng secret bindings. Đặt `NEON_AUTH_URL` và `AUTH_ORIGIN` bằng biến Worker. Triển khai bằng `npx wrangler deploy` từ `apps/api`.
6. Kiểm tra `/health`, `/ready` có `syncProtocol: 2`, phản hồi 401 khi thiếu phiên và bộ kiểm thử tích hợp API.

## Rollback

Dùng phiên bản Worker trước từ Cloudflare Deployments nếu API phát sinh lỗi. Giữ migration đã áp dụng và sửa bằng migration tiến tới. Khôi phục PostgreSQL sang nhánh riêng rồi đối soát trước khi chuyển kết nối. APK thử nghiệm có thể cài lại qua cùng khóa ký và versionCode phù hợp. Xuất backup trước thao tác có thể xóa dữ liệu Android.

## Build nghiệm thu công nợ có đồng bộ

Để thử cloud trên một Worker QA đã chạy migration 005, build APK với `--dart-define=MONEYFLOW_API_URL=https://<worker-qa>` và liên kết một tài khoản QA trong Cài đặt. Build mặc định để trống endpoint và tiếp tục hoạt động offline. Chỉ dùng dữ liệu tổng hợp và một database QA riêng để thử migration, gửi lại mutation, pull và khôi phục. Không áp dụng migration production trong lượt nghiệm thu.

## MoneyFlow cá nhân 1.0.5 (8) — PR #12

Từ bản này bỏ lối vào sao lưu, khôi phục, nhập và xuất file trong Cài đặt; đồng bộ qua email/Neon là luồng chuyển thiết bị. Hướng dẫn sao lưu file ở các phần trên chỉ còn áp dụng cho bản cũ có tính năng đó. Kiểm tra toàn bộ dữ liệu đã đồng bộ trước khi đổi thiết bị; không xóa dữ liệu ứng dụng khi còn sự kiện chờ hoặc xung đột. Đồng bộ không thay thế bản sao lưu vận hành PostgreSQL.

Trước khi phân phối APK mới: kiểm thử migration `006_account_tombstones.sql` trên PostgreSQL cô lập; tạo nhánh dự phòng Neon QA, chạy migration qua `scripts/migrate.mjs` theo đúng thứ tự, kiểm tra push/pull giữa hai thiết bị và đối soát số dư. Không áp dụng migration production trước nghiệm thu. Xác minh signer hiện có, applicationId `vn.tnt.moneyflow`, versionCode 8 và cài đè không mất dữ liệu. Giữ APK cũ và dữ liệu server cho tới khi hoàn tất.

### Monitoring dành cho TNT.Hub

Endpoint `GET /monitor/summary` chỉ bật khi Worker có biến `TNT_MONITOR_ENVIRONMENT=production` và secret riêng `TNT_MONITOR_TOKEN` gồm 64 ký tự hex ngẫu nhiên. Đặt secret tại phần **Settings → Variables and Secrets** của Worker. Có thể khai báo `TNT_MONITOR_COMMIT` bằng SHA của bản được triển khai nếu quy trình phát hành biết chính xác giá trị đó. Collector dùng `Authorization: Bearer <secret>` và chu kỳ 5 phút. Endpoint dùng lại kiểm tra catalog của `/ready`, giới hạn một kiểm tra mỗi 30 giây trên một isolate và chờ tối đa 2,5 giây. Thiết lập rate limiting cho đường dẫn này tại ingress khi phiên bản triển khai hỗ trợ. Response chứa readiness, giao thức sync và commit nếu có. Chỉ số lịch sử đồng bộ cần một nguồn tổng hợp riêng.
