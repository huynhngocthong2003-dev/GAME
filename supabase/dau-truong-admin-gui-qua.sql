-- Chạy 1 lần trong Supabase → SQL Editor (New query → dán toàn bộ → Run). Chạy lại nhiều lần cũng an toàn.
-- TRANG ADMIN GỬI QUÀ ĐẦY ĐỦ: ngoài Vàng, thư có thể kèm Tinh Tú, vật phẩm, bóng cụ thể, bóng ngẫu nhiên theo bậc, ngoại trang.
--   · Bóng cụ thể người chơi đã có → đổi thành 10 mảnh của bóng đó (dùng nâng sao).
--   · Ngoại trang: số ngày dùng (0 = vĩnh viễn).
--   · Bóng ngẫu nhiên theo bậc: chọn số lượng (1–20); bốc các quả khác nhau người chơi chưa có, thiếu → 190 Tinh Tú/quả.
-- File này tự đủ: gồm cả hàm Nhận quà mới nhất (quà ra mắt, khung BXH tuần vẫn hoạt động như cũ).

-- 1) Các cột đính kèm của thư
alter table public.orb_mail add column if not exists ball_pool text[];
alter table public.orb_mail add column if not exists gift_ball text;
alter table public.orb_mail add column if not exists cos_item text;
alter table public.orb_mail add column if not exists cos_days int;
alter table public.orb_mail add column if not exists stars int not null default 0;
alter table public.orb_mail add column if not exists items jsonb;
alter table public.orb_mail add column if not exists balls text[];
alter table public.orb_mail add column if not exists pool_n int not null default 1; -- số bóng ngẫu nhiên bốc từ ball_pool

-- 2) Ẩn thư: thư còn quà chưa nhận thì chưa cho xoá
create or replace function public.orb_mail_hide(p_id bigint)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  update public.orb_mail set hidden_at = now()
   where id = p_id and user_id = auth.uid() and hidden_at is null
     and (claimed_at is not null or (gold = 0 and coalesce(stars, 0) = 0 and items is null and coalesce(cardinality(balls), 0) = 0
                                     and coalesce(cardinality(ball_pool), 0) = 0 and cos_item is null));
  return found;
end $$;

-- 3) Nhận quà: Vàng · Tinh Tú · vật phẩm · bóng cụ thể · bóng ngẫu nhiên · ngoại trang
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
  stars_add bigint := 0;
  cos jsonb; own jsonb; ex jsonb;
  until_ms bigint := null; prev numeric;
  it jsonb; k text; v numeric;
  b text; i int; balls_new text[] := '{}'; shards jsonb; shard_add jsonb := '{}'::jsonb;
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
  owned := coalesce((select array_agg(x) from jsonb_array_elements_text(
             case when jsonb_typeof(cur.save -> 'unlocked') = 'array' then cur.save -> 'unlocked' else '[]'::jsonb end) x), '{}'::text[]);
  -- bóng ngẫu nhiên chưa sở hữu (bốc pool_n quả khác nhau; thiếu bóng chưa có → mỗi quả thiếu đổi 190 Tinh Tú)
  if coalesce(cardinality(m.ball_pool), 0) > 0 then
    for i in 1 .. greatest(1, least(coalesce(m.pool_n, 1), 20)) loop
      select x into b from unnest(m.ball_pool) x where not (x = any(owned)) order by random() limit 1;
      if b is not null then owned := owned || b; balls_new := balls_new || b; pick := coalesce(pick, b);
      else stars_add := stars_add + 190; end if;
    end loop;
  end if;
  -- bóng cụ thể: chưa có → mở khoá · đã có → +10 mảnh của bóng đó
  shards := case when jsonb_typeof(newsave -> 'shards') = 'object' then newsave -> 'shards' else '{}'::jsonb end;
  if coalesce(cardinality(m.balls), 0) > 0 then
    foreach b in array m.balls loop
      if b = any(owned) then
        shards := jsonb_set(shards, array[b], to_jsonb(coalesce(case when jsonb_typeof(shards -> b) = 'number' then (shards ->> b)::int end, 0) + 10));
        shard_add := jsonb_set(shard_add, array[b], to_jsonb(coalesce((shard_add ->> b)::int, 0) + 10));
      else owned := owned || b; balls_new := balls_new || b; end if;
    end loop;
    newsave := jsonb_set(newsave, '{shards}', shards);
  end if;
  if cardinality(balls_new) > 0 then newsave := jsonb_set(newsave, '{unlocked}', to_jsonb(owned)); end if;
  -- Tinh Tú
  stars_add := stars_add + coalesce(m.stars, 0);
  if stars_add > 0 then
    stars := greatest(0, coalesce(case when jsonb_typeof(cur.save -> 'stars') = 'number' then (cur.save ->> 'stars')::numeric end, 0))::bigint + stars_add;
    newsave := jsonb_set(newsave, '{stars}', to_jsonb(stars));
  end if;
  -- vật phẩm (chỉ các loại game có)
  if m.items is not null and jsonb_typeof(m.items) = 'object' then
    it := case when jsonb_typeof(newsave -> 'items') = 'object' then newsave -> 'items' else '{}'::jsonb end;
    for k, v in select key, (value #>> '{}')::numeric from jsonb_each(m.items) where jsonb_typeof(value) = 'number' loop
      if k in ('ticket', 'core', 'stone', 'charm', 'swap', 'revive') and v > 0 then
        it := jsonb_set(it, array[k], to_jsonb(least(999999, coalesce(case when jsonb_typeof(it -> k) = 'number' then (it ->> k)::numeric end, 0) + v)::bigint));
      end if;
    end loop;
    newsave := jsonb_set(newsave, '{items}', it);
  end if;
  -- ngoại trang: thêm vào cos.own; có hạn (ngày > 0) thì ghi cos.exp; khung viền tự trang bị
  if m.cos_item is not null then
    cos := case when jsonb_typeof(newsave -> 'cos') = 'object' then newsave -> 'cos' else '{}'::jsonb end;
    own := case when jsonb_typeof(cos -> 'own') = 'array' then cos -> 'own' else '[]'::jsonb end;
    if not (own ? m.cos_item) then own := own || to_jsonb(m.cos_item); end if;
    ex := case when jsonb_typeof(cos -> 'exp') = 'object' then cos -> 'exp' else '{}'::jsonb end;
    if coalesce(m.cos_days, 7) > 0 then
      until_ms := (extract(epoch from now() + make_interval(days => coalesce(m.cos_days, 7))) * 1000)::bigint;
      prev := case when jsonb_typeof(ex -> m.cos_item) = 'number' then (ex ->> m.cos_item)::numeric end;
      if prev is not null and prev > until_ms then until_ms := prev::bigint; end if;
      ex := jsonb_set(ex, array[m.cos_item], to_jsonb(until_ms));
    else
      ex := ex - m.cos_item; -- vĩnh viễn: bỏ hạn cũ nếu có
    end if;
    cos := jsonb_set(jsonb_set(cos, '{own}', own), '{exp}', ex);
    if m.cos_item like 'fr\_%' then cos := jsonb_set(cos, '{frame}', to_jsonb(m.cos_item)); end if;
    newsave := jsonb_set(newsave, '{cos}', cos);
  end if;
  update public.orb_saves set save = newsave, version = cur.version + 1, updated_at = now() where user_id = uid;
  update public.orb_mail set claimed_at = now(), read_at = coalesce(read_at, now()), gift_ball = pick where id = m.id;
  return jsonb_build_object('ok', true, 'version', cur.version + 1, 'gold', newgold, 'added', m.gold, 'ball', pick,
    'stars', stars, 'stars_added', stars_add, 'items', newsave -> 'items', 'items_added', m.items,
    'balls', to_jsonb(balls_new), 'shards', newsave -> 'shards', 'shards_added', shard_add,
    'cos', m.cos_item, 'cos_until', until_ms);
end $$;
revoke all on function public.orb_mail_hide(bigint), public.orb_mail_claim(bigint, int) from public, anon;
grant execute on function public.orb_mail_hide(bigint), public.orb_mail_claim(bigint, int) to authenticated;

-- 4) Admin gửi thư kèm quà đầy đủ (gửi tất cả hoặc danh sách ID đã tích)
drop function if exists public.orb_admin_send_gift(text[], boolean, text, text, int, int, int, jsonb, text[], text[], text, int);
create or replace function public.orb_admin_send_gift(
  p_player_ids text[], p_all boolean, p_title text, p_body text, p_days int default 30,
  p_gold int default 0, p_stars int default 0, p_items jsonb default null,
  p_balls text[] default null, p_ball_pool text[] default null, p_cos text default null, p_cos_days int default 0, p_pool_n int default 1)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  bt uuid := gen_random_uuid();
  ids text[];
  n int;
  miss text[];
  items jsonb := null;
  k text; v numeric;
  exp timestamptz := case when coalesce(p_days, 0) > 0 then now() + make_interval(days => p_days) end;
begin
  if not public.orb_is_admin() then raise exception 'Chỉ quản trị viên'; end if;
  if char_length(trim(coalesce(p_title, ''))) not between 1 and 80 then raise exception 'Tiêu đề 1–80 ký tự'; end if;
  if char_length(coalesce(p_body, '')) > 1000 then raise exception 'Nội dung tối đa 1000 ký tự'; end if;
  if coalesce(p_gold, 0) not between 0 and 1000000 then raise exception 'Vàng mỗi thư 0–1.000.000'; end if;
  if coalesce(p_stars, 0) not between 0 and 100000 then raise exception 'Tinh Tú mỗi thư 0–100.000'; end if;
  if coalesce(cardinality(p_balls), 0) > 30 or coalesce(cardinality(p_ball_pool), 0) > 120 then raise exception 'Quá nhiều bóng'; end if;
  if exists (select 1 from unnest(coalesce(p_balls, '{}') || coalesce(p_ball_pool, '{}')) x where x !~ '^[a-z0-9_]{2,24}$') then raise exception 'Mã bóng không hợp lệ'; end if;
  if p_cos is not null and p_cos !~ '^[a-z0-9_]{2,24}$' then raise exception 'Mã ngoại trang không hợp lệ'; end if;
  if coalesce(p_cos_days, 0) not between 0 and 365 then raise exception 'Số ngày ngoại trang 0–365'; end if;
  if coalesce(p_pool_n, 1) not between 1 and 20 then raise exception 'Số bóng ngẫu nhiên 1–20'; end if;
  -- vật phẩm: chỉ các loại game có, mỗi loại 1–1000
  if p_items is not null and jsonb_typeof(p_items) = 'object' then
    for k, v in select key, (value #>> '{}')::numeric from jsonb_each(p_items) where jsonb_typeof(value) = 'number' loop
      if k not in ('ticket', 'core', 'stone', 'charm', 'swap', 'revive') then raise exception 'Vật phẩm không hợp lệ: %', k; end if;
      if v < 0 or v > 1000 then raise exception 'Số lượng vật phẩm 0–1000'; end if;
      if v > 0 then items := coalesce(items, '{}'::jsonb) || jsonb_build_object(k, v::int); end if;
    end loop;
  end if;
  if coalesce(p_all, false) then
    insert into public.orb_mail (user_id, kind, title, body, gold, stars, items, balls, ball_pool, pool_n, cos_item, cos_days, sender, batch_id, expires_at)
    select user_id, 'gift', trim(p_title), coalesce(p_body, ''), coalesce(p_gold, 0), coalesce(p_stars, 0), items,
           nullif(p_balls, '{}'), nullif(p_ball_pool, '{}'), coalesce(p_pool_n, 1), p_cos, coalesce(p_cos_days, 0), auth.uid(), bt, exp
      from public.orb_saves;
    get diagnostics n = row_count;
    miss := '{}';
  else
    select array_agg(distinct upper(replace(trim(x), '#', ''))) into ids from unnest(coalesce(p_player_ids, '{}')) x where trim(x) <> '';
    if ids is null or array_length(ids, 1) is null then raise exception 'Chưa chọn người nhận'; end if;
    if array_length(ids, 1) > 2000 then raise exception 'Tối đa 2000 người nhận mỗi lần (dùng "gửi tất cả")'; end if;
    insert into public.orb_mail (user_id, kind, title, body, gold, stars, items, balls, ball_pool, pool_n, cos_item, cos_days, sender, batch_id, expires_at)
    select s.user_id, 'gift', trim(p_title), coalesce(p_body, ''), coalesce(p_gold, 0), coalesce(p_stars, 0), items,
           nullif(p_balls, '{}'), nullif(p_ball_pool, '{}'), coalesce(p_pool_n, 1), p_cos, coalesce(p_cos_days, 0), auth.uid(), bt, exp
      from public.orb_saves s where s.player_id = any (ids);
    get diagnostics n = row_count;
    select coalesce(array_agg(x), '{}') into miss from unnest(ids) x where not exists (select 1 from public.orb_saves s where s.player_id = x);
  end if;
  insert into public.orb_admin_log (admin_id, action, detail)
  values (auth.uid(), 'send_mail', jsonb_build_object('batch_id', bt, 'all', coalesce(p_all, false), 'to', to_jsonb(coalesce(ids, '{}'::text[])),
          'title', trim(p_title), 'gold', coalesce(p_gold, 0), 'sent', n, 'missing', to_jsonb(miss),
          'gift', jsonb_strip_nulls(jsonb_build_object('stars', nullif(coalesce(p_stars, 0), 0), 'items', items, 'balls', to_jsonb(nullif(p_balls, '{}')),
                                   'pool', case when coalesce(cardinality(p_ball_pool), 0) > 0 then cardinality(p_ball_pool) end, 'pool_n', case when coalesce(cardinality(p_ball_pool), 0) > 0 then coalesce(p_pool_n, 1) end, 'cos', p_cos, 'cos_days', case when p_cos is not null then coalesce(p_cos_days, 0) end))));
  return jsonb_build_object('ok', true, 'sent', n, 'batch_id', bt, 'missing', to_jsonb(miss));
end $$;
revoke all on function public.orb_admin_send_gift(text[], boolean, text, text, int, int, int, jsonb, text[], text[], text, int, int) from public, anon;
grant execute on function public.orb_admin_send_gift(text[], boolean, text, text, int, int, int, jsonb, text[], text[], text, int, int) to authenticated;

-- 5) Lịch sử gửi kèm mô tả quà
create or replace function public.orb_admin_mail_log2(p_limit int default 50)
returns table (id bigint, created_at timestamptz, admin_email text, title text, gold int, is_all boolean, sent int, claimed bigint, missing jsonb, gift jsonb)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.orb_is_admin() then raise exception 'Chỉ quản trị viên'; end if;
  return query
    select l.id, l.created_at, u.email::text, l.detail ->> 'title', (l.detail ->> 'gold')::int, (l.detail ->> 'all')::boolean, (l.detail ->> 'sent')::int,
           (select count(*) from public.orb_mail m where m.batch_id = (l.detail ->> 'batch_id')::uuid and m.claimed_at is not null),
           l.detail -> 'missing', l.detail -> 'gift'
      from public.orb_admin_log l left join auth.users u on u.id = l.admin_id
     where l.action = 'send_mail'
     order by l.created_at desc
     limit greatest(1, least(coalesce(p_limit, 50), 500));
end $$;
revoke all on function public.orb_admin_mail_log2(int) from public, anon;
grant execute on function public.orb_admin_mail_log2(int) to authenticated;
