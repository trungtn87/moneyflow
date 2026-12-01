# Kiến trúc

Flutter dùng Riverpod quản lý trạng thái và GoRouter điều hướng. Drift quản lý kết nối SQLite, migration và transaction. Cloudflare Workers tiếp nhận REST qua Hono, truy cập Neon bằng kết nối dành riêng cho runtime. Client tạo UUID để có thể ghi dữ liệu khi mất mạng.

## ADR 0001 · Sổ cái VND

VND được lưu bằng số nguyên đồng. Mỗi tài khoản sổ cái có một loại kinh tế cố định. Số dư và báo cáo đọc chung các bút toán. Mở rộng đa tiền tệ yêu cầu mô hình tỷ giá và tài khoản đối ứng.

## ADR 0002 · Hủy và chỉnh sửa

Giao dịch gốc và các bút toán đã ghi được giữ lại. Ghi đảo tại ngày nghiệp vụ gốc, sau đó ghi bản thay thế với ngày nghiệp vụ do người dùng chọn. Một thay đổi hoàn tất trong một transaction SQLite.
