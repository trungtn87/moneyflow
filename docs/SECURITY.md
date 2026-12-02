# Báo cáo bảo mật

- SQLite trên Android dùng SQLCipher. Khóa 256 bit sinh bằng nguồn ngẫu nhiên bảo mật và lưu qua Secure Storage. Chương trình yêu cầu hỗ trợ cipher trước khi mở dữ liệu. Kiểm thử mở lại file thiếu khóa đã bị từ chối.
- PIN được biến đổi bằng PBKDF2-HMAC-SHA256 với salt riêng và 600.000 vòng. Độ trễ tăng sau nhiều lần sai. Sinh trắc học gọi API hệ điều hành. Ảnh chụp trong trình đa nhiệm Android 13 trở lên bị tắt.
- File sao lưu mã hóa dùng AES-256-GCM và PBKDF2-HMAC-SHA256. Kiểm thử từ chối mật khẩu sai và checksum sai. JSON, CSV và XLSX xuất theo yêu cầu người dùng ở dạng đọc được.
- CI xác nhận APK mặc định không yêu cầu quyền Internet. Bản phát hành cấu hình endpoint HTTPS có quyền này để đồng bộ tùy chọn; token được gắn với endpoint đã liên kết. Thông báo công nợ dùng nội dung chung. Widget mặc định ẩn số tiền.

## Hồ sơ backend thử nghiệm

- Worker cấp token thiết bị 256 bit và lưu bản băm SHA-256 trong Neon. Hạn phiên 30 ngày. Worker xác thực lại mỗi yêu cầu và chặn phiên đã thu hồi. Giới hạn OTP theo khóa HMAC của IP và email.
- Role Worker chỉ có quyền gọi các hàm được cấp. Kiểm thử PostgreSQL xác nhận role runtime bị từ chối đọc trực tiếp bảng bút toán và phiên người dùng khác không đọc hay ghi chéo sổ.
- Log Worker có mã yêu cầu, tuyến, trạng thái và thời lượng.
- npm audit và kiểm tra phụ thuộc Dart nằm trong CI. PIN, sinh trắc học và nhắc hạn cần xác nhận trên Android thật trước khi kết luận release.
