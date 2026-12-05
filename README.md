# ⚔ Đấu Trường Quả Cầu Anime

Game đối kháng quả cầu anime chạy trên trình duyệt (điện thoại & máy tính), giao diện tiếng Việt:
- **Đấu Trường**: đấu quả cầu, Hỗn Chiến 6 người, xếp hạng, chơi online & kết bạn.
- **⚔ Đại Chiến Pha Lê**: đánh theo đường, gọi bóng, tiến hoá qua 5 thời kỳ, tuyệt chiêu theo thời kỳ, đấu máy (4 mức) hoặc đấu với bạn.

**Chơi:** https://huynhngocthong2003-dev.github.io/dai-chien-cau-ca/dau-truong/

## Cấu trúc
- `apps/game-client/public/dau-truong/index.html` – toàn bộ game (1 file HTML tự chứa).
- `apps/game-client/public/dau-truong/admin.html` – app quản trị (hòm thư, quà, sao lưu).
- `apps/game-client/public/index.html` – trang gốc, tự chuyển tới `/dau-truong/`.
- `scripts/` – build bản web (`build-site.mjs`, `build-dau-truong.mjs`) và máy chủ chạy thử (`dev-server.mjs`).
- `supabase/` – SQL tài khoản, hòm thư, xếp hạng (xem `docs/DAU_TRUONG_SETUP.md`).

## Lệnh
```bash
pnpm install
pnpm dev     # http://localhost:5173/dau-truong/  (thêm ?mockroom để thử đấu bạn giữa 2 tab)
pnpm test    # kiểm tra trang game
pnpm lint
pnpm build   # apps/game-client/dist
```
Đẩy lên `main` → GitHub Actions tự kiểm thử, build và đăng lên GitHub Pages.
