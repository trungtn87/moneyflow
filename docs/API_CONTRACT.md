# Hợp đồng REST

Đặc tả OpenAPI 3.1 trong [packages/contracts/openapi.json](../packages/contracts/openapi.json). Chạy `node apps/api/scripts/openapi.ts` để tạo lại schema từ bộ kiểm tra Zod.

| Tuyến | Chức năng |
| --- | --- |
| `GET /health` | Kiểm tra Worker |
| `GET /ready` | Kiểm tra đường tới PostgreSQL |
| `POST /v1/auth/code` | Yêu cầu mã đăng nhập email từ Neon Auth |
| `POST /v1/auth/session` | Xác minh OTP và cấp phiên thiết bị |
| `GET /v1/devices` | Liệt kê thiết bị của người dùng |
| `DELETE /v1/devices/{id}` | Thu hồi thiết bị trong phạm vi tài khoản |
| `POST /v1/sync/push` | Gửi batch ghi theo UUID và revision |
| `GET /v1/sync/pull` | Nhận trang thay đổi sau cursor |

Mobile dùng HTTPS và Authorization Bearer. Các thông báo lỗi và log chứa mã yêu cầu, trạng thái và mã lỗi kỹ thuật đã lọc.
