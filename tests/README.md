# Kiểm thử MoneyFlow

- Flutter có kiểm thử SQLite, quy tắc tài chính, SQLite mã hóa, định kỳ, backup/restore và widget UI trong `apps/mobile/test`.
- PostgreSQL thật chạy các kịch bản REST trong `apps/api/src/postgres.integration.test.ts`. Kịch bản dùng danh tính tổng hợp với CSDL PostgreSQL thật.
- `node --test tests/migration-upgrade.test.mjs` kiểm tra nâng migration 003 lên 004 sau khi đã ghi bút toán. `TEST_DATABASE_URL` phải trỏ tới PostgreSQL kiểm thử còn trống. Test rollback cả dữ liệu và schema khi kết thúc.
- [Ma trận nghiệm thu](../docs/ACCEPTANCE_TESTS.md) theo dõi những phép thử cần Android hoặc dịch vụ cloud thật.

## Kiểm thử trên Neon và Cloudflare QA

Bộ kiểm thử REST có thể chạy qua driver Neon HTTP bằng `TEST_DATABASE_TRANSPORT=neon-http`. Đặt `TEST_DATABASE_URL` và `TEST_RUNTIME_DATABASE_URL` bằng kết nối của nhánh QA đã áp dụng migration. Role runtime QA là `moneyflow_qa_runtime`, có cùng quyền truy cập hàm với runtime chính. Lấy kết nối từ kho bí mật.

Khi đặt `TEST_DEPLOYED_WORKER_URL` tới hostname HTTPS của `moneyflow-api-qa`, cùng bộ kiểm thử gửi truy cập REST qua Worker đã triển khai. Phiên thiết bị tổng hợp được tạo trong CSDL QA, dùng Bearer qua các tuyến production và bị thu hồi khi test kết thúc. Bộ thử tập trung vào giao dịch, đồng bộ, cách ly tài nguyên và phiên. Bài nghiệm thu gửi và nhận OTP thật dùng hộp thư thử nghiệm riêng.
