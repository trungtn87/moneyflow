# Định dạng sao lưu

JSON v1 gồm `data` chứa UTF-8 JSON mã hóa base64 và `sha256` là checksum base64 của các byte trước khi mã hóa. Payload gồm `version` và `events` theo thứ tự phát lại, dùng schema mutation trong OpenAPI. File dành cho di chuyển sổ tài chính giữa các bản cài. PIN, khóa SQLite, phiên đăng nhập và tùy chọn cục bộ nằm ngoài payload.

File .mfbackup chứa `format`, salt 16 byte, nonce 12 byte, ciphertext và MAC 16 byte. Các trường byte mã hóa base64. Khóa AES-256 được dẫn xuất từ mật khẩu bằng PBKDF2-HMAC-SHA256 với 600.000 vòng. Giá trị format dùng làm dữ liệu xác thực bổ sung của AES-GCM. Chính sách nhập file giới hạn 15 MB.

Khôi phục hợp nhất lịch sử trong một transaction. Sự kiện đã có với cùng UUID và nội dung được bỏ qua. Xung đột UUID, phiên bản hoặc quy tắc ghi sổ làm rollback toàn bộ lần khôi phục.

CSV UTF-8 gồm `date,operation,amount,account_id,category,note,id`. Nhập hỗ trợ thu nhập và chi tiêu với tài khoản UUID đã tồn tại. Các dòng trùng theo UUID hoặc nội dung chuẩn hóa được loại ở phần xem trước.

Dùng `node scripts/check-backup.mjs FILE` để kiểm tra checksum và đếm sự kiện trước khi khôi phục. Với .mfbackup, lấy mật khẩu từ biến môi trường `MONEYFLOW_BACKUP_PASSPHRASE`. Hãy khôi phục trong app để áp dụng kiểm tra tham chiếu và ghi sổ.
