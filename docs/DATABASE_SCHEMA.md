# Cơ sở dữ liệu

SQLite trên thiết bị và PostgreSQL trên Neon đều dùng UUID, tiền nguyên đồng VND, timestamp ghi UTC và ngày nghiệp vụ độc lập. Nhật ký đồng bộ giữ payload lịch sử. Số dư được truy vấn từ bút toán.

| PostgreSQL | SQLite | Vai trò |
| --- | --- | --- |
| `users`, `devices` | Secure Storage và `settings` | Tài khoản, phiên, thiết bị và tùy chọn |
| `books` | `books` | Phạm vi sổ tài chính |
| `accounts` | `accounts` | Nguồn tiền, danh mục, vốn, công nợ và tài sản |
| `transactions` | `transactions` | Giao dịch, ngày nghiệp vụ, bản đảo và bản thay thế |
| `ledger_entries` | `entries` | Các dòng Debit/Credit bất biến |
| `financial_items` | `items` | Hồ sơ tài khoản, mục tiêu, ngân sách và quy tắc định kỳ |
| `sync_events` | `outbox`, `remote_events`, `conflicts` | Nhật ký thay đổi, retry và bản thay đổi cần xử lý |
| `rate_limits` | | Hạn mức theo phiên hoặc khóa băm của địa chỉ/email |

PostgreSQL dùng khóa ghép `(user_id, id)` trong các quan hệ. Trigger kiểm tra cân bằng ở lúc commit, chặn cập nhật và xóa bút toán. Chỉnh sửa giao dịch chỉ thay đổi trạng thái bản cũ và thêm bút toán đảo/thay thế. Index phủ các đường đọc sổ, ngày, nguồn tiền và cursor.

## ADR 0003 · Mô hình chuẩn hóa theo sổ cái

Tài khoản sổ cái kiêm vai trò của các thực thể nguồn tiền, thu nhập, chi phí, tài sản và công nợ qua loại tài khoản bất biến. Phân chia danh mục nằm trong dòng bút toán. Thẻ, điều khoản nợ và các kế hoạch dùng hồ sơ có revision. Giá trị định giá, dư nợ và phần gốc đã trả được đọc từ bút toán. Một nhóm nghiệp vụ dùng một giao dịch cơ sở dữ liệu.
