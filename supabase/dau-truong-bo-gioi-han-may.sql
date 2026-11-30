-- Chạy 1 lần trong Supabase → SQL Editor (New query → dán toàn bộ → Run). Chạy lại nhiều lần cũng an toàn.
-- Đấu Xếp Hạng với máy: KHÔNG giới hạn số trận có điểm mỗi ngày; trả rõ lý do khi trận thắng không được cộng điểm (đã đủ số trận đấu máy có điểm trong 24 giờ).
-- Trước đây lý do này chỉ ghi vào lịch sử, màn kết quả chỉ thấy "hai bên xác nhận · +0 RP".
-- Chạy lại nhiều lần an toàn.
create or replace function public.orb_ranked_bot_apply(m public.orb_ranked_bot_matches, p_won boolean, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare cfg public.orb_ranked_config; a public.orb_rank; n int; mul numeric; d int; ma int; ta int;
begin
  select * into cfg from public.orb_ranked_config where id = 1;
  perform public.orb_rank_row(m.user_id);
  select * into a from public.orb_rank where user_id = m.user_id and season = m.season for update;
  if not found then return; end if;
  select count(*) into n from public.orb_ranked_bot_matches
   where user_id = m.user_id and settled and delta is not null and settled_at > now() - interval '24 hours';
  mul := case when n >= cfg.bot_daily_max then 0 else cfg.bot_mul end;
  if p_won then d := round(cfg.win_even * mul); ma := round(cfg.mmr_k * 0.5 * mul);
  else d := -round(cfg.loss_even * mul); ma := -round(cfg.mmr_k * 0.5 * mul); end if;
  if a.placement < cfg.placement_games then d := greatest(0, d * 2); end if;
  ta := public.orb_rank_tier(a.rp);
  if d < 0 and public.orb_rank_tier(greatest(0, a.rp + d)) < ta and a.shield > 0 then d := public.orb_rank_floor(ta) - a.rp; a.shield := a.shield - 1; end if;
  d := greatest(d, -a.rp);
  insert into public.orb_rank_history (user_id, season, match_id, result, rp_before, rp_after, delta, mmr_before, mmr_after, opponent_name, reason)
  values (m.user_id, m.season, m.id, case when p_won then 'win' else 'loss' end, a.rp, a.rp + d, d, a.mmr, a.mmr + ma, m.bot_name,
          p_reason || case when mul = 0 then ' · không tính điểm (giới hạn trận trong ngày)' else '' end)
  on conflict (user_id, match_id) do nothing;
  update public.orb_rank set rp = rp + d, mmr = mmr + ma, wins = wins + p_won::int, losses = losses + (not p_won)::int,
         placement = least(placement + 1, 999), peak_rp = greatest(peak_rp, rp + d), updated_at = now(),
         shield = case when public.orb_rank_tier(rp + d) > public.orb_rank_tier(rp) then cfg.tier_shield else a.shield end
   where user_id = m.user_id and season = m.season;
  update public.orb_ranked_bot_matches set settled = true, won = p_won, delta = d,
         reason = p_reason || case when mul = 0 then ' · không tính điểm: đã đủ ' || cfg.bot_daily_max || ' trận đấu máy có điểm trong 24 giờ' else '' end,
         settled_at = now() where id = m.id;
end $$;
revoke all on function public.orb_ranked_bot_apply(public.orb_ranked_bot_matches, boolean, text) from public, anon, authenticated;

-- Bỏ giới hạn số trận đấu máy có điểm trong 24 giờ (theo yêu cầu chủ game).
alter table public.orb_ranked_config alter column bot_daily_max set default 1000000;
update public.orb_ranked_config set bot_daily_max = 1000000 where id = 1;
