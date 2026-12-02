# Kiến trúc

Flutter dùng Riverpod quản lý trạng thái và GoRouter điều hướng. Drift quản lý kết nối SQLite, migration và transaction. Ứng dụng cá nhân ghi và đọc dữ liệu trong SQLite mã hóa trên thiết bị. File sao lưu mã hóa dùng để khôi phục hoặc chuyển dữ liệu sang máy mới.

## ADR 0001 · Sổ cái VND

VND được lưu bằng số nguyên đồng. Mỗi tài khoản sổ cái có một loại kinh tế cố định. Số dư và báo cáo đọc chung các bút toán. Mở rộng đa tiền tệ yêu cầu mô hình tỷ giá và tài khoản đối ứng.

## ADR 0002 · Hủy và chỉnh sửa

Giao dịch gốc và các bút toán đã ghi được giữ lại. Ghi đảo tại ngày nghiệp vụ gốc, sau đó ghi bản thay thế với ngày nghiệp vụ do người dùng chọn. Một thay đổi hoàn tất trong một transaction SQLite.

## ADR 0004 · Bản Android cá nhân

Bản Android bỏ luồng đăng nhập và kết nối Worker. Mã API và migration được giữ để lưu lại giai đoạn thử nghiệm cloud. Schema SQLite và nhật ký hiện có tiếp tục được dùng cho file sao lưu để giữ khả năng mở dữ liệu từ bản trước.

## ADR 0005 · Đồng bộ cloud sau khi liên kết tài khoản

Bản build có endpoint HTTPS có thể liên kết phiên đồng bộ qua Worker và Neon. SQLite xử lý nghiệp vụ và báo cáo tại chỗ. Mutation nhóm công nợ giữ nguyên tử từ SQLite qua PostgreSQL, rồi trở lại SQLite khi pull và khôi phục.


Trước lần mở SQLite v3, app tạo một bản sao SQLCipher trong vùng lưu trữ riêng, xác minh tính toàn vẹn rồi mới cập nhật schema. Bản sao dùng khóa SQLCipher của thiết bị. Người dùng chuyển giữa hai package Android bằng file sao lưu mã hóa xuất từ app cũ.

Bản có endpoint HTTPS hiển thị đồng bộ trong Cài đặt. App kiểm tra Worker có hỗ trợ giao thức đồng bộ 2 trước khi gửi dữ liệu. SQLite lưu liên kết tài khoản và endpoint. Secure Storage giữ token. Đăng xuất giữ nguyên sổ, nhật ký và outbox trên máy. Khi đăng nhập lại, app tiếp tục từ cursor đã lưu. Máy mới đăng nhập cùng tài khoản và phát lại nhật ký từ cursor 0.
