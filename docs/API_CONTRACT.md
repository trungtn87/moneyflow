# Hợp đồng REST

Đặc tả OpenAPI 3.1 trong [packages/contracts/openapi.json](../packages/contracts/openapi.json). Chạy `node apps/api/scripts/openapi.ts` để tạo lại schema từ bộ kiểm tra Zod.

| Tuyến | Chức năng |
| --- | --- |
| `GET /health` | Kiểm tra Worker |
| `GET /ready` | Kiểm tra PostgreSQL và trả `syncProtocol: 2` khi migration 005 sẵn sàng |
| `POST /v1/auth/code` | Yêu cầu mã đăng nhập email từ Neon Auth |
| `POST /v1/auth/session` | Xác minh OTP và cấp phiên thiết bị |
| `GET /v1/devices` | Liệt kê thiết bị của người dùng |
| `DELETE /v1/devices/{id}` | Thu hồi thiết bị trong phạm vi tài khoản |
| `POST /v1/sync/push` | Gửi batch ghi theo UUID và revision |
| `GET /v1/sync/pull` | Nhận trang thay đổi sau cursor |

Mobile dùng HTTPS và Authorization Bearer. Các thông báo lỗi và log chứa mã yêu cầu, trạng thái và mã lỗi kỹ thuật đã lọc.

## Mutation công nợ

`debt_batch` có `base=0`, `entityId` là UUID khoản nợ và `data={id,mutations}`. Danh sách có 1–30 mutation con theo thứ tự phụ thuộc, gồm các loại có sẵn. PostgreSQL hoàn tác toàn bộ nhóm nếu một mutation con xung đột hoặc bất hợp lệ. Pull phát đúng một sự kiện cho cả nhóm. API vẫn đọc mutation cũ gửi độc lập sau migration.

Opening chỉ có thể sửa trong batch của tài khoản phải trả, phải thu hoặc thẻ. Bản đảo phải đối ứng khớp bản gốc. Bản thay thế giữ nguồn, loại, sổ và ngày nghiệp vụ gốc. Giao dịch trả gốc hoặc lãi có thể có ngày kỳ `debtDue` trong JSON `input`. Bản mobile bật cloud cần Worker và PostgreSQL có migration 005.
