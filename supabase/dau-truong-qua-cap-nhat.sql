-- Chạy 1 lần trong Supabase → SQL Editor (New query → dán toàn bộ → Run). Chạy lại nhiều lần cũng an toàn (không gửi trùng thư).
-- QUÀ SAU CẬP NHẬT: gửi vào hòm thư của TOÀN BỘ người chơi có tài khoản 1 thư "1 quả cầu bậc S ngẫu nhiên + 5.000 Vàng".
--   · Bấm Nhận quà: +5.000 Vàng và 1 bóng bậc S ngẫu nhiên bạn CHƯA có (gồm cả Binh Trưởng Dây Móc, Chiến Binh Hoá Khổng Lồ).
--   · Đã có đủ mọi bóng S → đổi bóng thành 190 Tinh Tú (vẫn nhận 5.000 Vàng).
--   · Tài khoản tạo mới trước 31/01/2027 cũng tự nhận thư này. Thư hết hạn sau 30 ngày.
-- File này tự đủ: đã gồm các cột & hàm Nhận quà mới nhất (không cần chạy file khác trước).

-- 1) Thư có thể đính kèm 1 món ngoại trang có hạn dùng
alter table public.orb_mail add column if not exists ball_pool text[];
alter table public.orb_mail add column if not exists gift_ball text;
alter table public.orb_mail add column if not exists cos_item text;
alter table public.orb_mail add column if not exists cos_days int;

-- 2) Ẩn thư: thư còn quà chưa nhận thì chưa cho xoá
create or replace function public.orb_mail_hide(p_id bigint)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  update public.orb_mail set hidden_at = now()
   where id = p_id and user_id = auth.uid() and hidden_at is null
     and (claimed_at is not null or (gold = 0 and coalesce(cardinality(ball_pool), 0) = 0 and cos_item is null));
  return found;
end $$;

-- 3) Nhận quà: Vàng + bóng ngẫu nhiên (quà ra mắt) + ngoại trang có hạn (khung BXH tuần)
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
  cos jsonb; own jsonb; ex jsonb;
  until_ms bigint := null; prev numeric;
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
  -- bóng ngẫu nhiên chưa sở hữu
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
  -- ngoại trang có hạn: thêm vào cos.own, ghi hạn cos.exp (mili giây), tự trang bị khung
  if m.cos_item is not null then
    until_ms := (extract(epoch from now() + make_interval(days => coalesce(m.cos_days, 7))) * 1000)::bigint;
    cos := case when jsonb_typeof(newsave -> 'cos') = 'object' then newsave -> 'cos' else '{}'::jsonb end;
    own := case when jsonb_typeof(cos -> 'own') = 'array' then cos -> 'own' else '[]'::jsonb end;
    if not (own ? m.cos_item) then own := own || to_jsonb(m.cos_item); end if;
    ex := case when jsonb_typeof(cos -> 'exp') = 'object' then cos -> 'exp' else '{}'::jsonb end;
    prev := case when jsonb_typeof(ex -> m.cos_item) = 'number' then (ex ->> m.cos_item)::numeric end;
    if prev is not null and prev > until_ms then until_ms := prev::bigint; end if;
    ex := jsonb_set(ex, array[m.cos_item], to_jsonb(until_ms));
    cos := jsonb_set(jsonb_set(cos, '{own}', own), '{exp}', ex);
    if m.cos_item like 'fr\_%' then cos := jsonb_set(cos, '{frame}', to_jsonb(m.cos_item)); end if;
    newsave := jsonb_set(newsave, '{cos}', cos);
  end if;
  update public.orb_saves set save = newsave, version = cur.version + 1, updated_at = now() where user_id = uid;
  update public.orb_mail set claimed_at = now(), read_at = coalesce(read_at, now()), gift_ball = pick where id = m.id;
  return jsonb_build_object('ok', true, 'version', cur.version + 1, 'gold', newgold, 'added', m.gold, 'ball', pick, 'stars', stars,
                            'cos', m.cos_item, 'cos_until', until_ms);
end $$;
revoke all on function public.orb_mail_hide(bigint), public.orb_mail_claim(bigint, int) from public, anon;
grant execute on function public.orb_mail_hide(bigint), public.orb_mail_claim(bigint, int) to authenticated;


-- 4) Danh sách bóng bậc S có thể nhận (không gồm 3 bóng chỉ do slime triệu hồi)
create or replace function public.orb_update_s_pool() returns text[] language sql immutable as $$
  select array['gojo','sukuna','goku','darkblade','rosesword','hookcaptain','titanshifter','nebula','karma','solar','gadget','wukong','slimeking','hook',
               'parasite','eclipse','shrinkdomain','invert','storm','icewall','gravity','purifier','phoenix','ninefox','aquaslime']::text[];
$$;

-- 5) Gửi thư cho 1 tài khoản (bỏ qua nếu đã có thư này)
create or replace function public.orb_update_gift_for(p_uid uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.orb_mail where user_id = p_uid and title = '🎁 Quà cập nhật: 1 bóng S + 5.000 Vàng') then return; end if;
  insert into public.orb_mail (user_id, kind, title, body, gold, ball_pool, expires_at)
  values (p_uid, 'event', '🎁 Quà cập nhật: 1 bóng S + 5.000 Vàng',
          'Cảm ơn bạn đã đồng hành! Bản cập nhật mới: Sảnh chính mới, giao diện gọn 1 màn hình, 2 sân đấu mới (Sân Bốn Mùa, Sân Ấn Ký), 5 quả cầu mới (Binh Trưởng Dây Móc, Chiến Binh Hoá Khổng Lồ, Nữ Kiếm Khăn Đỏ, Khổng Lồ Thiết Giáp, Thiếu Niên Mưu Lược), khung & nền ảnh đại diện, khung BXH tuần cho top 10. Bấm Nhận quà để nhận 5.000 Vàng và NGẪU NHIÊN 1 quả cầu bậc S bạn chưa có (đã có đủ thì đổi thành 190 Tinh Tú).',
          5000, public.orb_update_s_pool(), now() + interval '30 days');
end $$;
revoke all on function public.orb_update_gift_for(uuid) from public, anon, authenticated;

-- 6) Gửi cho toàn bộ người chơi hiện có
select public.orb_update_gift_for(user_id) from public.orb_saves;

-- 7) Tài khoản mới tạo (trước 31/01/2027) cũng nhận
create or replace function public.orb_update_gift_trg() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if now() < timestamptz '2027-01-31 23:59:59+07' then perform public.orb_update_gift_for(new.user_id); end if;
  return new;
end $$;
drop trigger if exists orb_update_gift on public.orb_saves;
create trigger orb_update_gift after insert on public.orb_saves for each row execute function public.orb_update_gift_trg();

-- Kiểm tra: số thư quà cập nhật đã gửi
select count(*) as so_thu_qua_cap_nhat from public.orb_mail where title = '🎁 Quà cập nhật: 1 bóng S + 5.000 Vàng';
