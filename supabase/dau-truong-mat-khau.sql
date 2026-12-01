-- Chạy 1 lần trong Supabase → SQL Editor (New query → dán toàn bộ → Run). Chạy lại nhiều lần cũng an toàn.
-- Quên mật khẩu: quản trị viên cấp MẬT KHẨU TẠM cho người chơi (không ai xem được mật khẩu cũ – chỉ lưu dạng mã hoá một chiều).
-- Người chơi đăng nhập bằng mật khẩu tạm → game nhắc đổi mật khẩu mới (Hồ sơ → Tài khoản → Đổi mật khẩu).

-- ghi nhật ký vào bảng orb_admin_log có sẵn (tạo ở bản cập nhật Hòm thư / Quản trị)

create or replace function public.orb_admin_reset_password(p_player_id text)
returns text language plpgsql volatile security definer set search_path = public, auth, extensions as $$
declare
  uid uuid;
  pid text := upper(replace(coalesce(p_player_id, ''), '#', ''));
  abc text := 'ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
  rnd bytea := gen_random_bytes(10);
  pw text := '';
begin
  if not public.orb_is_admin() then raise exception 'Chỉ quản trị viên'; end if;
  select user_id into uid from public.orb_saves where player_id = pid;
  if uid is null then raise exception 'Không tìm thấy người chơi'; end if;
  for i in 0..9 loop pw := pw || substr(abc, 1 + get_byte(rnd, i) % length(abc), 1); end loop;
  update auth.users
     set encrypted_password = crypt(pw, gen_salt('bf', 10)),
         raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || jsonb_build_object('temp_pw', true),
         updated_at = now()
   where id = uid;
  insert into public.orb_admin_log (admin_id, action, detail) values (auth.uid(), 'reset_password', jsonb_build_object('player_id', pid));
  return pw;
end $$;

revoke all on function public.orb_admin_reset_password(text) from public, anon;
grant execute on function public.orb_admin_reset_password(text) to authenticated, service_role;

-- Cấp mật khẩu tạm THEO EMAIL: dùng cho tài khoản chung (vd chỉ chơi game Câu Cá, chưa có mã người chơi Đấu Trường)
create or replace function public.orb_admin_reset_password_email(p_email text)
returns text language plpgsql volatile security definer set search_path = public, auth, extensions as $$
declare
  uid uuid;
  em text := lower(trim(coalesce(p_email, '')));
  abc text := 'ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789';
  rnd bytea := gen_random_bytes(10);
  pw text := '';
begin
  if not public.orb_is_admin() then raise exception 'Chỉ quản trị viên'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Email không hợp lệ'; end if;
  select id into uid from auth.users where lower(email) = em limit 1;
  if uid is null then raise exception 'Không có tài khoản nào dùng email này'; end if;
  for i in 0..9 loop pw := pw || substr(abc, 1 + get_byte(rnd, i) % length(abc), 1); end loop;
  update auth.users
     set encrypted_password = crypt(pw, gen_salt('bf', 10)),
         raw_user_meta_data = coalesce(raw_user_meta_data, '{}'::jsonb) || jsonb_build_object('temp_pw', true),
         updated_at = now()
   where id = uid;
  insert into public.orb_admin_log (admin_id, action, detail) values (auth.uid(), 'reset_password', jsonb_build_object('email', em));
  return pw;
end $$;

revoke all on function public.orb_admin_reset_password_email(text) from public, anon;
grant execute on function public.orb_admin_reset_password_email(text) to authenticated, service_role;
