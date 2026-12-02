# Quy tắc tài chính

Debit và Credit phải cân bằng trong từng nhóm bút toán VND. Tài sản mang số dư Debit. Nợ phải trả mang số dư Credit. Tài sản ròng bằng tài sản trừ nợ phải trả.

| Nghiệp vụ | Debit | Credit |
| --- | --- | --- |
| Số dư tiền đầu kỳ | Tiền | Vốn đầu kỳ |
| Thu nhập | Tiền | Thu nhập |
| Chi tiêu | Chi phí | Tiền hoặc dư nợ thẻ |
| Chuyển tiền | Tiền nhận | Tiền gửi |
| Vay | Tiền | Phải trả |
| Trả gốc | Phải trả | Tiền |
| Trả lãi | Chi phí lãi | Tiền |
| Cho vay | Phải thu | Tiền |
| Thu hồi gốc | Tiền | Phải thu |
| Nhận lãi | Tiền | Thu nhập lãi |
| Hoàn tiền chi tiêu | Tiền hoặc dư nợ thẻ | Chi phí |
| Thanh toán thẻ | Dư nợ thẻ | Tiền |
| Mua tài sản | Tài sản | Tiền |
| Định giá tăng | Tài sản | Vốn do định giá |

Các khoản điều chỉnh ghi vào vốn với lý do bắt buộc. Lịch sử dùng UTC cho thời điểm ghi và ngày nghiệp vụ riêng cho báo cáo.

Khi mua bằng thẻ, toàn bộ chi phí và dư nợ được ghi tại ngày mua. Lịch trả góp của giao dịch dự kiến gốc chia đều và lãi theo dư nợ giảm dần. Chênh lệch nguyên đồng được phân bổ vào các kỳ đầu. Khoản trả thẻ chỉ giảm tiền và nợ. Lãi hoặc phí thực tế được ghi là giao dịch chi khi phát sinh.

## Công nợ và điều khoản khoản vay

- Số dư đầu kỳ phải trả, phải thu và thẻ ghi đối ứng vốn đầu kỳ. Sửa số nhập nhầm đảo bút toán tại ngày nghiệp vụ gốc rồi ghi bản thay thế cùng ngày. Đặt về 0 chỉ ghi đảo. Thao tác giữ nguyên tiền, thu nhập, chi phí và các bút toán đã ghi.
- Form chỉnh sửa đọc gốc từ opening còn hiệu lực. Vay thêm và trả nợ là nghiệp vụ mới. Chặn sửa opening nếu kết quả làm dư nợ âm. Người dùng có thể kiểm tra và sửa giao dịch đã nhập nhầm trong lịch sử.
- Lịch dự kiến tính theo ngày nghiệp vụ Việt Nam. Hợp đồng có thể trả gốc linh hoạt, trả lãi định kỳ và gốc cuối kỳ, hoặc trả góp gốc đều. Lãi suất 0 hỗ trợ khoản vay không lãi. Thẻ có sao kê và lịch trả góp khoản mua riêng.
- Lãi theo tháng, quý hoặc năm áp dụng 12, 4 hoặc 1 kỳ/năm. Kỳ ngắn tính theo số ngày trong kỳ danh nghĩa. ACT/365 và ACT/360 tính theo ngày thực tế. Tách đoạn tại ngày thay đổi lãi suất hoặc dư gốc, rồi làm tròn một lần đến đồng theo quy tắc nửa lên. Ngày neo 29–31 lùi về cuối tháng ngắn và giữ nguyên cho tháng kế tiếp.
- Lãi suất suy ra là lãi danh nghĩa làm tròn đến 0,01 điểm phần trăm. Nhập riêng phần lãi, gốc và số ngày khi hợp đồng dùng ACT. Tiền lãi nhập tay được giữ cho kỳ tham chiếu khi điều kiện khoản vay còn khớp.
- Tiền gốc và lãi thực trả có bút toán riêng trong cùng thao tác. Tiền gốc giảm dư nợ, lãi thực trả vào chi phí hoặc thu nhập. Kỳ liên kết đọc giao dịch còn hiệu lực, kể cả khi người dùng sửa hoặc hủy khoản thanh toán.
- Lịch dự kiến, sửa lãi dự kiến và gia hạn chỉ thay dữ liệu điều khoản. Sau xác nhận, tất toán và vay lại ghi nhận dòng tiền thực trả và thực vay trong một thao tác. Khoản mới giữ liên kết đến khoản cũ. Tiền khả dụng ở Tổng quan gồm tiền mặt, ngân hàng và ví chưa lưu trữ của sổ được chọn.
