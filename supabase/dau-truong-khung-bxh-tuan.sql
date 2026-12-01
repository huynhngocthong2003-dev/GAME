-- Chạy 1 lần trong Supabase → SQL Editor (New query → dán toàn bộ → Run). Chạy lại nhiều lần cũng an toàn.
-- KHUNG BXH TUẦN: cuối mỗi tuần (Chủ nhật 23:59 giờ Việt Nam) top 10 Bảng Xếp Hạng mùa hiện tại nhận khung qua Hòm thư.
--   · Hạng 1: Khung Quán Quân Tuần · Hạng 2: Khung Á Quân Tuần · Hạng 3: Khung Hạng Ba Tuần · Hạng 4–10: Khung Top 10 Tuần
--   · Khung dùng 7 ngày kể từ lúc bấm Nhận quà (tự trang bị). Thư giữ 14 ngày.
-- Cần tiện ích pg_cron: nếu dòng "create extension" báo lỗi quyền, bật pg_cron ở Database → Extensions rồi chạy lại.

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

-- 4) Bảng ghi top 10 mỗi tuần (để không gửi trùng)
create table if not exists public.orb_rank_weekly (
  week text not null,              -- vd 2026-W49
  pos int not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  player_id text,
  name text,
  rp int,
  created_at timestamptz not null default now(),
  primary key (week, user_id)
);
alter table public.orb_rank_weekly enable row level security;
revoke all on public.orb_rank_weekly from anon, authenticated;

-- 5) Chốt top 10 tuần + gửi khung qua Hòm thư. Trả số thư đã gửi (0 nếu tuần này đã gửi).
create or replace function public.orb_weekly_rank_rewards(p_week text default null)
returns int language plpgsql security definer set search_path = public as $$
declare
  wk text := coalesce(p_week, to_char(now() at time zone 'Asia/Ho_Chi_Minh', 'IYYY-"W"IW'));
  cfg public.orb_ranked_config;
  r record;
  n int := 0;
  fr text; nm text;
begin
  if exists (select 1 from public.orb_rank_weekly where week = wk) then return 0; end if;
  select * into cfg from public.orb_ranked_config where id = 1;
  for r in
    select x.user_id, x.player_id, x.name, x.rp from public.orb_rank x
     where x.season = cfg.season and (x.wins + x.losses) > 0
     order by x.rp desc, x.wins desc, x.updated_at
     limit 10
  loop
    n := n + 1;
    fr := case n when 1 then 'fr_rk1' when 2 then 'fr_rk2' when 3 then 'fr_rk3' else 'fr_rk10' end;
    nm := case n when 1 then 'Khung Quán Quân Tuần' when 2 then 'Khung Á Quân Tuần' when 3 then 'Khung Hạng Ba Tuần' else 'Khung Top 10 Tuần' end;
    insert into public.orb_rank_weekly (week, pos, user_id, player_id, name, rp) values (wk, n, r.user_id, r.player_id, r.name, r.rp);
    insert into public.orb_mail (user_id, kind, title, body, gold, cos_item, cos_days, expires_at)
    values (r.user_id, 'ranking', left('🏆 BXH tuần ' || wk || ': Hạng #' || n, 80),
            'Chúc mừng bạn đứng hạng #' || n || ' Bảng Xếp Hạng tuần ' || wk || ' (' || r.rp || ' RP)! Bấm Nhận quà để nhận ' || nm || ' – dùng 7 ngày, tự trang bị làm khung ảnh đại diện.',
            0, fr, 7, now() + interval '14 days');
  end loop;
  return n;
end $$;
revoke all on function public.orb_weekly_rank_rewards(text) from public, anon, authenticated;

-- 6) Lịch tự chạy: Chủ nhật 23:59 giờ Việt Nam = Chủ nhật 16:59 UTC
create extension if not exists pg_cron;
select cron.unschedule(jobid) from cron.job where jobname = 'orb_weekly_rank_rewards';
select cron.schedule('orb_weekly_rank_rewards', '59 16 * * 0', $$select public.orb_weekly_rank_rewards()$$);

-- Kiểm tra lịch đã đặt:
select jobname, schedule, command from cron.job where jobname = 'orb_weekly_rank_rewards';
-- (Tuỳ chọn) gửi ngay cho tuần hiện tại để thử: select public.orb_weekly_rank_rewards();
