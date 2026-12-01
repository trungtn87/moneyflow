# Đồng bộ

Mỗi ghi cục bộ hoàn thành cùng outbox. Mỗi mutation có UUID cố định và phiên bản cơ sở. Server cung cấp cursor tăng đơn điệu trong phạm vi người dùng. Xung đột được giữ lại để kiểm tra và xử lý.
