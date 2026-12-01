-- Chạy 1 lần trong Supabase → SQL Editor (New query → dán toàn bộ → Run). Chạy lại nhiều lần cũng an toàn (không gửi trùng thư).
-- QUÀ RA MẮT: gửi vào hòm thư của TOÀN BỘ người chơi có tài khoản 1 thư quà "1 quả cầu bậc S ngẫu nhiên".
--   · Khi bấm nhận: máy chủ chọn ngẫu nhiên 1 bóng bậc S người chơi CHƯA có và thêm vào bản lưu tài khoản.
--   · Đã có đủ mọi bóng S → đổi thành 190 Tinh Tú.
--   · Tài khoản tạo mới trước 31/01/2027 cũng tự nhận thư này.
--   · Thư hết hạn sau 30 ngày.

-- 1) Thư có thể đính kèm "1 bóng ngẫu nhiên trong danh sách"
alter table public.orb_mail add column if not exists ball_pool text[];
alter table public.orb_mail add column if not exists gift_ball text;

-- 2) Ẩn thư: thư có bóng chưa nhận thì chưa cho xoá
create or replace function public.orb_mail_hide(p_id bigint)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  update public.orb_mail set hidden_at = now()
   where id = p_id and user_id = auth.uid() and hidden_at is null
     and (claimed_at is not null or (gold = 0 and coalesce(cardinality(ball_pool), 0) = 0));
  return found;
end $$;

-- 3) Nhận quà: cộng Vàng (như cũ) + thêm 1 bóng ngẫu nhiên chưa sở hữu (nếu thư có ball_pool)
create or replace function public.orb_mail_claim(p_id bigint, p_expected int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  m public.orb_mail;
  cur public.orb_saves;
  newgold bigint;
  newsave jsonb;
  owned text[];
  pick text;
  stars bigint := null;
begin
  if uid is null then raise exception 'Chưa đăng nhập'; end if;
  select * into m from public.orb_mail where id = p_id and user_id = uid for update;
  if not found then raise exception 'Không tìm thấy thư'; end if;
  if m.claimed_at is not null then return jsonb_build_object('ok', false, 'reason', 'claimed'); end if;
  if m.expires_at is not null and m.expires_at < now() then return jsonb_build_object('ok', false, 'reason', 'expired'); end if;
  select * into cur from public.orb_saves where user_id = uid for update;
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_save'); end if;
  if p_expected is distinct from cur.version then
    return jsonb_build_object('ok', false, 'reason', 'stale', 'version', cur.version);
  end if;
  perform public.orb_backup_rotate(uid, cur.save, cur.version);
  newgold := greatest(0, coalesce(case when jsonb_typeof(cur.save -> 'gold') = 'number' then (cur.save ->> 'gold')::numeric end, 0))::bigint + m.gold;
  newsave := jsonb_set(cur.save, '{gold}', to_jsonb(newgold));
  if coalesce(cardinality(m.ball_pool), 0) > 0 then
    owned := coalesce((select array_agg(x) from jsonb_array_elements_text(
               case when jsonb_typeof(cur.save -> 'unlocked') = 'array' then cur.save -> 'unlocked' else '[]'::jsonb end) x), '{}'::text[]);
    select b into pick from unnest(m.ball_pool) b where not (b = any(owned)) order by random() limit 1;
    if pick is not null then
      newsave := jsonb_set(newsave, '{unlocked}',
        (case when jsonb_typeof(newsave -> 'unlocked') = 'array' then newsave -> 'unlocked' else '[]'::jsonb end) || to_jsonb(pick));
    else
      stars := greatest(0, coalesce(case when jsonb_typeof(cur.save -> 'stars') = 'number' then (cur.save ->> 'stars')::numeric end, 0))::bigint + 190;
      newsave := jsonb_set(newsave, '{stars}', to_jsonb(stars));
    end if;
  end if;
  update public.orb_saves set save = newsave, version = cur.version + 1, updated_at = now() where user_id = uid;
  update public.orb_mail set claimed_at = now(), read_at = coalesce(read_at, now()), gift_ball = pick where id = m.id;
  return jsonb_build_object('ok', true, 'version', cur.version + 1, 'gold', newgold, 'added', m.gold, 'ball', pick, 'stars', stars);
end $$;
revoke all on function public.orb_mail_hide(bigint), public.orb_mail_claim(bigint, int) from public, anon;
grant execute on function public.orb_mail_hide(bigint), public.orb_mail_claim(bigint, int) to authenticated;

-- 4) Danh sách bóng bậc S có thể nhận (không gồm 3 bóng chỉ do slime triệu hồi)
create or replace function public.orb_launch_s_pool() returns text[] language sql immutable as $$
  select array['gojo','sukuna','goku','darkblade','rosesword','nebula','karma','solar','gadget','wukong','slimeking','hook',
               'parasite','eclipse','shrinkdomain','invert','storm','icewall','gravity','purifier','phoenix','ninefox','aquaslime']::text[];
$$;

-- 5) Gửi thư cho 1 tài khoản (bỏ qua nếu đã có thư này)
create or replace function public.orb_launch_gift_for(p_uid uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.orb_mail where user_id = p_uid and title = '🎁 Quà ra mắt: 1 quả cầu bậc S') then return; end if;
  insert into public.orb_mail (user_id, kind, title, body, gold, ball_pool, expires_at)
  values (p_uid, 'event', '🎁 Quà ra mắt: 1 quả cầu bậc S',
          'Mừng ra mắt Cửa Hàng Trực Tuyến, Vòng Quay Định Mệnh và hệ thống Nâng Sao! Bấm Nhận quà để nhận NGẪU NHIÊN 1 quả cầu bậc S bạn chưa có (đã có đủ thì đổi thành 190 Tinh Tú).',
          0, public.orb_launch_s_pool(), now() + interval '30 days');
end $$;
revoke all on function public.orb_launch_gift_for(uuid) from public, anon, authenticated;

-- 6) Gửi cho toàn bộ người chơi hiện có
select public.orb_launch_gift_for(user_id) from public.orb_saves;

-- 7) Tài khoản mới tạo (trước 31/01/2027) cũng nhận
create or replace function public.orb_launch_gift_trg() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if now() < timestamptz '2027-01-31 23:59:59+07' then perform public.orb_launch_gift_for(new.user_id); end if;
  return new;
end $$;
drop trigger if exists orb_launch_gift on public.orb_saves;
create trigger orb_launch_gift after insert on public.orb_saves for each row execute function public.orb_launch_gift_trg();

-- Kiểm tra: số thư quà ra mắt đã gửi
select count(*) as so_thu_qua_ra_mat from public.orb_mail where title = '🎁 Quà ra mắt: 1 quả cầu bậc S';
