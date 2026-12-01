# Cài đặt và vận hành

## Android

MoneyFlow hỗ trợ thiết bị Android 7.0 trở lên có ARM64. Với bản cài đè, giữ đúng applicationId `vn.moneyflow.moneyflow` và chứng thư ký của APK đang cài. Lưu bản APK phân phối gần nhất cùng versionCode, SHA-256 của APK và SHA-256 chứng thư trong hồ sơ phát hành của Owner. APK QA của CI dùng khóa tạm theo từng lượt chạy.

Để build từ mã nguồn, dùng Flutter 3.50.1, Dart 3.14, JDK Temurin 21, SDK 35 và 36, build-tools 36.0.0, CMake 3.22.1 và NDK 28.2.13676358. Local Notifications 22.3.3 hỗ trợ compile SDK 36. Dòng 23 yêu cầu compile SDK 37.

```sh
cd apps/mobile
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

### Ký và build APK phát hành

1. Lấy APK đang phân phối từ kho của Owner. Chạy `apksigner verify --verbose --print-certs previous.apk` và `aapt2 dump badging previous.apk` từ Android SDK Build Tools 36.0.0. Đối chiếu package, versionCode và SHA-256 chứng thư với hồ sơ phát hành. Với APK lấy từ thiết bị, dùng `adb shell pm path vn.moneyflow.moneyflow` để xác định đường dẫn, sau đó dùng `adb pull` để lấy APK.
2. Dùng `keytool -list -v -keystore /đường/dẫn/keystore -alias <alias>` để đối chiếu certificate SHA-256 với APK cũ. Chỉ dùng khóa khi fingerprint trùng và Owner xác nhận khóa còn được kiểm soát an toàn. Nếu thiếu khóa hoặc chứng thư khác, dừng phát hành và báo Owner.
3. Lưu keystore bên ngoài repo trong kho bí mật do Owner kiểm soát. Tạo hai bản sao lưu được mã hóa ở hai vị trí độc lập, quản lý mật khẩu trong kho bí mật và xác nhận mỗi bản sao có thể mở với cùng fingerprint. Giữ file keystore và mật khẩu ngoài GitHub, log CI và artifact. Khóa ký APK sideload cần được giữ cho mọi bản cập nhật. Nếu xuất bản qua Play App Signing, quản lý khóa upload và chứng thư ký ứng dụng Play theo hồ sơ riêng.
4. Tăng build number sau dấu `+` của `version` trong `apps/mobile/pubspec.yaml`. Lấy versionCode trong APK gần nhất làm mốc thực tế, kể cả khi bản cũ đã dùng split APK. Bản ARM64 sideload dùng `--target-platform android-arm64` với một APK duy nhất.
5. Nạp `MONEYFLOW_KEYSTORE_FILE`, `MONEYFLOW_KEYSTORE_PASSWORD`, `MONEYFLOW_KEY_ALIAS`, `MONEYFLOW_KEY_PASSWORD` và `MONEYFLOW_RELEASE_CERT_SHA256` từ môi trường ký của Owner. Đặt `ANDROID_HOME` trỏ đến Android SDK. Chạy lệnh dưới đây từ gốc repo.

```sh
bash scripts/build-android-release.sh /đường/dẫn/previous.apk
```

Gradle kiểm tra cấu hình ký và fingerprint. Script kiểm tra chữ ký của hai APK, package ID, versionCode tăng và ABI `arm64-v8a`. APK được tạo tại `apps/mobile/build/app/outputs/flutter-apk/app-release.apk`. Lưu log kiểm tra chữ ký và SHA-256 APK mà script in ra cùng hồ sơ phát hành.

### Nghiệm thu cài đè

Trên thiết bị thử ARM64, cài APK trước đó và tạo dữ liệu mẫu gồm sổ, nguồn tiền, giao dịch, công nợ, PIN và lịch nhắc. Bật widget và thông báo nếu đang kiểm thử các tính năng này. Ghi lại số dư, bút toán, dư nợ, ngày đến hạn, trạng thái widget và một lịch nhắc sắp đến. Xuất bản sao lưu mã hóa từ Cài đặt trước khi cập nhật.

Cài APK đã xác minh bằng `adb install -r app-release.apk`. Mở app, nhập PIN đã có và đối soát các giá trị với bản trước. Kiểm tra widget, đường dẫn ghi nhanh, sinh trắc học nếu đã bật và một thông báo thực sự xuất hiện sau giờ hẹn. Ghi phiên bản Android, phiên bản APK trước/sau và kết quả từng mục. Giữ ứng dụng và dữ liệu khi gặp lỗi cài đặt, sau đó kiểm tra package, signer và versionCode. Thực hiện nghiệm thu trên máy Owner sau khi bài thử dữ liệu tổng hợp đạt.

## Hạ tầng cloud thử nghiệm trước đây

Phần này lưu cách vận hành hạ tầng thử nghiệm. Bản Android cá nhân dùng SQLite và sao lưu bằng file.

Worker `moneyflow-api` truy cập dự án Neon MoneyFlow vùng Singapore bằng HTTP driver. Endpoint đã triển khai được ghi lại tại [moneyflow-api.trungtn87.workers.dev](https://moneyflow-api.trungtn87.workers.dev/health).

1. Chạy `npm ci --prefix apps/api`.
2. Dùng role migration và kết nối trực tiếp TLS trong `MIGRATION_DATABASE_URL` để chạy `node scripts/migrate.mjs`. Mỗi file migration được lưu SHA-256 và áp dụng trong transaction.
3. Tạo role PostgreSQL `moneyflow_runtime` có LOGIN, NOINHERIT, mật khẩu ngẫu nhiên, rồi áp dụng `packages/database/grants.sql`.
4. Bật Managed Better Auth trên nhánh Neon cần dùng và thêm origin Worker vào trusted domains. Kiểm tra cấp phát SMTP và luồng OTP trước khi cho người dùng liên kết.
5. Thêm `DATABASE_URL` runtime và `RATE_KEY` bằng secret bindings. Đặt `NEON_AUTH_URL` và `AUTH_ORIGIN` bằng biến Worker. Triển khai bằng `npx wrangler deploy` từ `apps/api`.
6. Kiểm tra `/health`, `/ready`, phản hồi 401 khi thiếu phiên và bộ kiểm thử tích hợp API.

## Rollback

Dùng phiên bản Worker trước từ Cloudflare Deployments nếu API phát sinh lỗi. Giữ migration đã áp dụng và sửa bằng migration tiến tới. Khôi phục PostgreSQL sang nhánh riêng rồi đối soát trước khi chuyển kết nối. APK thử nghiệm có thể cài lại qua cùng khóa ký và versionCode phù hợp. Xuất backup trước thao tác có thể xóa dữ liệu Android.
