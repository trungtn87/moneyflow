# Đồng bộ của giai đoạn thử nghiệm

Tài liệu này ghi lại thiết kế backend thử nghiệm. Bản Android cá nhân dùng SQLite và sao lưu, khôi phục bằng file.

1. Mobile ghi nghiệp vụ và mutation UUID vào SQLite trong cùng một transaction. Tạo sổ, nguồn và bút toán theo thứ tự phụ thuộc.
2. Push tối đa 30 mutation mỗi batch từ mobile. API chấp nhận tối đa 100. Server khóa hàng của user để sắp xếp thứ tự ghi, kiểm tra idempotency và revision. Batch trả về kết quả đến mutation lỗi đầu tiên. Bản đảo và bản thay thế cùng một mutation.
3. Backend trả cursor dưới dạng chuỗi thập phân. Mất phản hồi có thể gửi lại UUID và nội dung ban đầu. API xác nhận lại cursor cũ. Client giữ outbox đến khi đọc được cursor đầy đủ.
4. Pull theo trang. SQLite ghi sự kiện, cursor và cập nhật dữ liệu trong transaction cục bộ. Trang trung gian được lưu trước khi đổi kết quả hiển thị. Client dựa trên thứ tự cursor server và không so sánh đồng hồ thiết bị để chọn bản thắng.
5. Xung đột được giữ bên cạnh phiên bản server đang có hiệu lực. API đọc bản thay thế cuối cùng để hiển thị đúng giá trị đã được ghi sổ. Người dùng có thể nhận bản cloud hoặc áp dụng lại sửa giao dịch lên phiên bản mới nhất nếu giao dịch còn hiệu lực. Bản bị từ chối vẫn nằm trong journal xung đột.
6. Khi mất mạng, app giữ outbox và retry theo exponential backoff có jitter. Khi phiên bị thu hồi hoặc hết hạn, người dùng xác thực lại bằng email. Thiết bị trống xây lại sổ từ cursor 0.

## Giới hạn và phép thử

Đã thử retry, xung đột, phân trang, thu hồi và cô lập dữ liệu trên PostgreSQL cục bộ, driver Neon HTTP và tuyến HTTPS của Worker QA kết nối nhánh Neon QA. Các lượt QA dùng phiên thiết bị tổng hợp. SQLite đã qua kiểm thử phát lại nhiều trang. Việc xây lại working database quét journal khi có thay đổi. Cần đo trên lịch sử nhiều năm và thử cài lại, mất mạng giữa request, hết hạn phiên và hòa giải trên hai thiết bị qua Worker thật.
