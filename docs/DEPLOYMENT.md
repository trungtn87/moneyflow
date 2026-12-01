# Cài đặt và vận hành

## Android

Để cài APK cá nhân, dùng thiết bị Android 7.0 trở lên hỗ trợ ARM64. Bản này dùng chứng thư MoneyFlow QA. Mở APK trực tiếp hoặc chạy `adb install -r MoneyFlow-personal-arm64.apk`. Có thể cài đè bản QA tải từ workspace bằng cùng chứng thư để giữ dữ liệu tại chỗ. Tạo sổ và nguồn tiền để bắt đầu ghi chép. Cài đặt có PIN tùy chọn, nhắc lịch, sao lưu mã hóa và khôi phục từ file.

Để build từ mã nguồn, dùng Flutter 3.50.1, Dart 3.14, JDK Temurin 21, SDK 35 và 36, build-tools 36.0.0, CMake 3.22.1 và NDK 28.2.13676358. Local Notifications 22.3.3 hỗ trợ compile SDK 36. Dòng 23 yêu cầu compile SDK 37.

```sh
cd apps/mobile
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
flutter build appbundle --release
```

Ký AAB phát hành bằng khóa upload của Owner đặt ngoài repository. Cấu hình biến môi trường `MONEYFLOW_KEYSTORE_FILE`, `MONEYFLOW_KEYSTORE_PASSWORD`, `MONEYFLOW_KEY_ALIAS` và `MONEYFLOW_KEY_PASSWORD`. Gradle tạo AAB unsigned khi khóa chưa được cấu hình.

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

## Build nghiệm thu công nợ có đồng bộ

Để thử cloud trên một Worker QA đã chạy migration 005, build APK với `--dart-define=MONEYFLOW_API_URL=https://<worker-qa>` và liên kết một tài khoản QA trong Cài đặt. Build mặc định để trống endpoint và tiếp tục hoạt động offline. Chỉ dùng dữ liệu tổng hợp và một database QA riêng để thử migration, gửi lại mutation, pull và khôi phục. Không áp dụng migration production trong lượt nghiệm thu.
