# CLAUDE.md – Quy tắc phát triển ĐẤU TRƯỜNG QUẢ CẦU ANIME

Đọc file này trước mọi thay đổi. Sau đó đọc `docs/PROJECT_STATUS.md`.

## Lệnh thường dùng
```bash
pnpm install   # cài thư viện
pnpm dev       # chạy game ở http://localhost:5173/dau-truong/ (?mockroom: thử đấu bạn giữa 2 tab)
pnpm test      # Vitest: mã trong trang biên dịch được, manifest, chuyển hướng
pnpm lint      # ESLint
pnpm build     # build web (apps/game-client/dist)
```

## Cấu trúc
- `apps/game-client/public/dau-truong/index.html` – toàn bộ game, 1 file HTML tự chứa (Canvas2D, không framework).
- `apps/game-client/public/dau-truong/admin.html` – app quản trị.
- `apps/game-client/public/index.html` – trang gốc chuyển hướng tới `/dau-truong/`.
- `scripts/build-site.mjs` (chép public → dist), `scripts/build-dau-truong.mjs` (nạp supabase-js + cấu hình online), `scripts/dev-server.mjs`.
- `supabase/` – SQL của Đấu Trường (`dau-truong-*.sql`, `migrations/*orb*`). Migration cũ là lịch sử database, không xoá.
- `tests/`, `docs/`.

## Quy tắc bắt buộc
1. Kiểm tra cấu trúc dự án trước khi sửa; không tạo file trùng chức năng.
2. Không nút bấm “chết”: tính năng chưa làm phải hiển thị khóa + thông báo.
3. Không dữ liệu giả để đánh dấu hoàn thành. Không nhận đã xong khi chưa chạy `pnpm test`, `pnpm lint` và chơi thử thật bằng trình duyệt.
4. Không bỏ qua lỗi console.
5. Khóa phiên bản dependency (`save-exact=true`).
6. Không đưa secret/service-role key vào frontend (chỉ khóa anon công khai). Không lưu thông tin thanh toán. Repo công khai: không xuất dữ liệu người chơi.
7. Không triển khai giao dịch tiền thật hoặc phát hành store khi chưa có đồng ý của chủ dự án.
8. Sau mỗi thay đổi: cập nhật `CHANGELOG.md`, tạo git commit.

## Quy ước
- Văn bản hiển thị: tiếng Việt. Tên biến/hàm: tiếng Anh. Comment: tiếng Việt.
