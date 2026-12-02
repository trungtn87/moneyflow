# Giao thức đồng bộ

SQLite, sao lưu và khôi phục bằng file hoạt động độc lập. Đồng bộ HTTPS khả dụng trong bản build có endpoint tương thích.

1. Mobile ghi nghiệp vụ và mutation UUID vào SQLite trong cùng một transaction. Tạo sổ, nguồn và bút toán theo thứ tự phụ thuộc.
2. Push tối đa 30 mutation mỗi batch từ mobile. API chấp nhận tối đa 100. Server khóa hàng của user để sắp xếp thứ tự ghi, kiểm tra idempotency và revision. Batch trả về kết quả đến mutation lỗi đầu tiên. Bản đảo và bản thay thế cùng một mutation.
3. Backend trả cursor dưới dạng chuỗi thập phân. Mất phản hồi có thể gửi lại UUID và nội dung ban đầu. API xác nhận lại cursor cũ. Client giữ outbox đến khi đọc được cursor đầy đủ.
4. Pull theo trang. SQLite ghi sự kiện, cursor và cập nhật dữ liệu trong transaction cục bộ. Trang trung gian được lưu trước khi đổi kết quả hiển thị. Client dựa trên thứ tự cursor server và không so sánh đồng hồ thiết bị để chọn bản thắng.
5. Xung đột được giữ bên cạnh phiên bản server đang có hiệu lực. API đọc bản thay thế cuối cùng để hiển thị đúng giá trị đã được ghi sổ. Người dùng có thể nhận bản cloud hoặc áp dụng lại sửa giao dịch lên phiên bản mới nhất nếu giao dịch còn hiệu lực. Bản bị từ chối vẫn nằm trong journal xung đột.
6. Khi mất mạng, app giữ outbox và retry theo exponential backoff có jitter. Khi phiên bị thu hồi hoặc hết hạn, người dùng xác thực lại bằng email. Thiết bị trống xây lại sổ từ cursor 0.

## Giới hạn và phép thử

Đã thử retry, xung đột, phân trang, thu hồi và cô lập dữ liệu trên PostgreSQL cục bộ, driver Neon HTTP và tuyến HTTPS của Worker QA kết nối nhánh Neon QA. Các lượt QA dùng phiên thiết bị tổng hợp. SQLite đã qua kiểm thử phát lại nhiều trang. Việc xây lại working database quét journal khi có thay đổi. Cần đo trên lịch sử nhiều năm và thử cài lại, mất mạng giữa request, hết hạn phiên và hòa giải trên hai thiết bị qua Worker thật.

## Đồng bộ tùy chọn sau nâng cấp công nợ

Bản build có `--dart-define=MONEYFLOW_API_URL=https://<worker-qa>` hiển thị liên kết email trong Cài đặt. SQLite và file backup dùng được khi ngoại tuyến hoặc chưa liên kết. Bản build mặc định không cấu hình endpoint. Khóa phiên và token thiết bị dùng Secure Storage. Chỉ bật endpoint đã triển khai hợp đồng tương thích với migration 005.

SQLite ghi ledger, hồ sơ và outbox cùng transaction. Tạo khoản nợ, sửa opening, cập nhật liên kết kỳ thanh toán và tất toán/vay lại dùng `debt_batch`. PostgreSQL ghi cả batch hoặc hoàn tác cả nhóm, kể cả metadata. Một UUID nhóm có một cursor và được thử lại nguyên nội dung. Khi phát hiện xung đột, cả nhóm được giữ trong journal. Có thể chọn dữ liệu cloud rồi mở lại khoản nợ để nhập lại thay đổi từ phiên bản mới. Đồng bộ dừng gửi trong lúc cần giải quyết xung đột.

Backup v1 tiếp nhận nhóm công nợ khi khôi phục bằng bản app hỗ trợ Issue #2. Bản cập nhật vẫn đọc lịch sử v1 cũ. Khi đang có xung đột, backup lấy journal cloud đến cursor đã hiện thực hóa và các thay đổi còn trong outbox để khôi phục đúng dữ liệu đang hiển thị.


## Khôi phục đồng bộ P0

- Bản APK offline vẫn ghi đầy đủ mutation có UUID gốc vào outbox trong SQLite. Lần đồng bộ đầu gửi các mutation đó theo thứ tự cũ. Trên package Android mới, khôi phục file mã hóa để đưa cùng UUID vào outbox. Backend dùng UUID và revision để phát hiện retry hoặc xung đột.
- Trong lúc app mở và đã mở khóa, app tự đồng bộ sau lần ghi, khi trở lại foreground và kiểm tra thay đổi từ máy khác mỗi 45 giây. Lỗi mạng tiếp tục retry theo thời gian chờ tăng dần.
- SQLite theo dõi cursor đã tải và cursor đã áp dụng. Sau gián đoạn, trang cuối trống vẫn có thể hoàn tất áp dụng dữ liệu đã tải. Số thay đổi chờ bao gồm outbox và xung đột chưa giải quyết.
- Đăng xuất xóa token trên thiết bị rồi yêu cầu thu hồi phiên ở Worker. Khi mất mạng, phiên server hết hạn theo chính sách 30 ngày hoặc có thể được thu hồi từ mục Thiết bị sau đó. Sổ và liên kết sở hữu cục bộ được giữ để tiếp tục làm việc ngoại tuyến và đăng nhập lại.
