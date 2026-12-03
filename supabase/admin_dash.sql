-- spinfish.app — the owner's private dashboard (4.12.2026). The page: site/0rf4cicfxqj1k5ui16q1u0ut/ (not linked anywhere, noindex).
-- Who may read: only the accounts in public.sf_admins (empty in the repo; the owner's id is added by the run file, not here).
-- Everyone else — even a signed-in player — gets «not allowed» (42501); anon cannot call the functions at all.
-- Not part of the game's db version (db_check) — like site_stats.sql. Reads only; changes nothing in the game's tables.
-- Run: Supabase → SQL Editor → paste → Run (again after a change: create or replace).

create table if not exists public.sf_admins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  note    text,
  at      timestamptz not null default now()
);
alter table public.sf_admins enable row level security;
revoke all on public.sf_admins from public, anon, authenticated;

-- the lock: the caller must be in sf_admins (internal — called only by the two functions below)
create or replace function public.sf_admin_check() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not exists (select 1 from public.sf_admins a where a.user_id = auth.uid()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
end $$;
revoke all on function public.sf_admin_check() from public, anon, authenticated;

-- the numbers: players by days, retention, time, fish, economy, errors (Kyiv days; 30-day series)
create or replace function public.sf_admin_dash() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r jsonb;
begin
  perform public.sf_admin_check();
  with
    kd as (select (now() at time zone 'Europe/Kyiv')::date d),
    days as (select generate_series((select d from kd) - 29, (select d from kd), interval '1 day')::date d),
    u as (select id, is_anonymous anon, (created_at at time zone 'Europe/Kyiv')::date d0, created_at,
                 coalesce(raw_app_meta_data->'providers', '[]'::jsonb) prov
            from auth.users),
    pd as (select user_id, day, play_s, water_s from public.play_days where day >= (select d from kd) - 59),
    fish as (select user_id, (created_at at time zone 'Europe/Kyiv')::date d,
                    op->>'sp' sp, op->>'lake' lake, coalesce((op->>'kg')::numeric, 0) kg
               from public.wallet_ledger
              where k = 'fish' and ok and created_at >= now() - interval '31 days'),
    led as (select (created_at at time zone 'Europe/Kyiv')::date d, k, sum
              from public.wallet_ledger where ok and created_at >= now() - interval '31 days'),
    ret as (
      select n, round(100.0 * count(*) filter (where back) / nullif(count(*), 0)) pct, count(*) cohort
        from (select x.n, u.id,
                     exists (select 1 from pd where pd.user_id = u.id and pd.day = u.d0 + x.n) back
                from u cross join (values (1), (7), (30)) x(n)
               where u.d0 + x.n < (select d from kd) and u.d0 >= (select d from kd) - 59) r
       group by n),
    today_time as (select p.user_id, p.play_s, p.water_s from pd p where p.day = (select d from kd) and p.play_s > 0),
    who as (select user_id, coalesce(nullif(nick, ''), '?') || '#' || lpad(coalesce(tag, 0)::text, 4, '0') nick from public.profiles)
  select jsonb_build_object(
    'at', now(),
    'day', (select d from kd),
    'users', jsonb_build_object(
       'all', (select count(*) from u),
       'guests', (select count(*) from u where anon),
       'google', (select count(*) from u where prov ? 'google'),
       'apple', (select count(*) from u where prov ? 'apple'),
       'new_today', (select count(*) from u where d0 = (select d from kd)),
       'new_yday', (select count(*) from u where d0 = (select d from kd) - 1)),
    'active', jsonb_build_object(
       'dau', (select count(distinct user_id) from pd where day = (select d from kd) and play_s > 0),
       'dau_yday', (select count(distinct user_id) from pd where day = (select d from kd) - 1 and play_s > 0),
       'wau', (select count(distinct user_id) from pd where day > (select d from kd) - 7 and play_s > 0),
       'wau_prev', (select count(distinct user_id) from pd where day <= (select d from kd) - 7 and day > (select d from kd) - 14 and play_s > 0),
       'mau', (select count(distinct user_id) from pd where day > (select d from kd) - 30 and play_s > 0),
       'mau_prev', (select count(distinct user_id) from pd where day <= (select d from kd) - 30 and day > (select d from kd) - 60 and play_s > 0)),
    'series', (select jsonb_agg(jsonb_build_object(
         'd', days.d,
         'dau', (select count(distinct user_id) from pd where pd.day = days.d and play_s > 0),
         'new', (select count(*) from u where u.d0 = days.d),
         'fish', (select count(*) from fish where fish.d = days.d),
         'kg', (select round(coalesce(sum(kg), 0), 1) from fish where fish.d = days.d),
         'min', (select round(coalesce(avg(play_s), 0) / 60.0, 1) from pd where pd.day = days.d and play_s > 0)
       ) order by days.d) from days),
    'retention', (select jsonb_object_agg('d' || n, jsonb_build_object('pct', pct, 'n', cohort)) from ret),
    'time', jsonb_build_object(
       'avg_today_min', (select round(avg(play_s) / 60.0, 1) from today_time),
       'med_today_min', (select round(((percentile_cont(0.5) within group (order by play_s)) / 60.0)::numeric, 1) from today_time),
       'water_share', (select round(100.0 * sum(water_s) / nullif(sum(play_s), 0)) from today_time),
       'avg_7d_min', (select round(avg(play_s) / 60.0, 1) from pd where day > (select d from kd) - 7 and play_s > 0),
       'top_today', (select jsonb_agg(x) from (select w.nick, t.play_s s from today_time t left join who w using (user_id) order by t.play_s desc limit 5) x),
       'low_today', (select jsonb_agg(x) from (select w.nick, t.play_s s from today_time t left join who w using (user_id) order by t.play_s asc limit 5) x),
       'top_all', (select jsonb_agg(x) from (select w.nick, sum(d.play_s) s from public.play_devices d left join who w using (user_id) group by w.nick order by 2 desc limit 5) x)),
    'fish', jsonb_build_object(
       'anglers', (select count(distinct user_id) from fish where d = (select d from kd)),
       'n', (select count(*) from fish where d = (select d from kd)),
       'kg', (select round(coalesce(sum(kg), 0), 1) from fish where d = (select d from kd)),
       'n_yday', (select count(*) from fish where d = (select d from kd) - 1),
       'kg_yday', (select round(coalesce(sum(kg), 0), 1) from fish where d = (select d from kd) - 1),
       'species', (select jsonb_agg(x) from (select sp, count(*) n, round(sum(kg), 1) kg from fish where d > (select d from kd) - 7 group by sp order by 2 desc limit 8) x),
       'lakes', (select jsonb_agg(x) from (select lake, count(*) n, count(distinct user_id) p from fish where d > (select d from kd) - 7 group by lake order by 2 desc limit 10) x),
       'all_n', (select coalesce(sum(n), 0) from public.board_tot),
       'all_kg', (select round(coalesce(sum(kg), 0)) from public.board_tot)),
    'funnel', jsonb_build_object(
       'all', (select count(*) from u),
       'fish1', (select count(distinct user_id) from public.play_events where kind = 'fish1'),
       'lvl5', (select count(*) from public.wallets where lvl >= 5),
       'lvl10', (select count(*) from public.wallets where lvl >= 10),
       'linked', (select count(*) from u where not anon)),
    'econ', jsonb_build_object(
       'bal', (select coalesce(sum(bal), 0) from public.wallets),
       'in_today', (select coalesce(sum(sum), 0) from led where d = (select d from kd) and sum > 0),
       'out_today', (select coalesce(-sum(sum), 0) from led where d = (select d from kd) and sum < 0),
       'in_7d', (select coalesce(sum(sum), 0) from led where d > (select d from kd) - 7 and sum > 0),
       'out_7d', (select coalesce(-sum(sum), 0) from led where d > (select d from kd) - 7 and sum < 0),
       'by_k', (select jsonb_agg(x) from (select k, sum(sum) s, count(*) n from led where d > (select d from kd) - 7 and sum <> 0 group by k order by abs(sum(sum)) desc) x)),
    'health', jsonb_build_object(
       'err_today', (select coalesce(sum(n), 0) from public.client_errors where day = (select d from kd)),
       'err_yday', (select coalesce(sum(n), 0) from public.client_errors where day = (select d from kd) - 1),
       'err_top', (select jsonb_agg(x) from (select left(msg, 90) msg, plat, ver, sum(n) n, count(distinct user_id) p from public.client_errors where day > (select d from kd) - 7 group by 1, 2, 3 order by 4 desc limit 6) x),
       'sus', (select count(*) from public.wallets where sus is not null),
       'err_plat', (select jsonb_object_agg(coalesce(plat, '?'), n) from (select plat, sum(n) n from public.client_errors where day > (select d from kd) - 30 group by plat) x)),
    'langs', (select jsonb_object_agg(coalesce(lang, '?'), n) from (select lang, count(*) n from public.profiles group by lang) x),
    'countries', (select jsonb_agg(x) from (select coalesce(cc, '?') cc, count(*) n from public.profiles group by cc order by 2 desc limit 10) x),
    'versions', (select jsonb_agg(x) from (select game_version v, count(*) n from public.wallets where updated_at > now() - interval '7 days' group by 1 order by 2 desc limit 6) x)
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_dash() from public, anon;
grant execute on function public.sf_admin_dash() to authenticated;

-- the players: e-mail and name (Google / Apple), nick#tag, kind, level, Luska, xp, time, fish, last day
create or replace function public.sf_admin_players() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r jsonb;
begin
  perform public.sf_admin_check();
  select coalesce(jsonb_agg(x order by x.last_day desc nulls last, x.created desc), '[]'::jsonb) into r from (
    select u.id, u.email,
           coalesce((select coalesce(i.identity_data->>'full_name', i.identity_data->>'name') from auth.identities i
                      where i.user_id = u.id and coalesce(i.identity_data->>'full_name', i.identity_data->>'name') is not null limit 1),
                    u.raw_user_meta_data->>'full_name', u.raw_user_meta_data->>'name') as name,
           case when u.is_anonymous then 'guest'
                when coalesce(u.raw_app_meta_data->'providers', '[]'::jsonb) ? 'apple'
                 and coalesce(u.raw_app_meta_data->'providers', '[]'::jsonb) ? 'google' then 'both'
                when coalesce(u.raw_app_meta_data->'providers', '[]'::jsonb) ? 'apple' then 'apple'
                when coalesce(u.raw_app_meta_data->'providers', '[]'::jsonb) ? 'google' then 'google'
                else coalesce(u.raw_app_meta_data->>'provider', '?') end as kind,
           u.created_at as created, u.last_sign_in_at as signin,
           pr.nick, pr.tag, pr.lang, pr.cc, pr.hidden,
           w.lvl, w.bal, w.xp, w.karma, w.game_version as ver, w.sus is not null as sus,
           (select sum(d.play_s) from public.play_devices d where d.user_id = u.id) as play_s,
           (select sum(d.water_s) from public.play_devices d where d.user_id = u.id) as water_s,
           (select max(d.day) from public.play_days d where d.user_id = u.id) as last_day,
           (select count(*) from public.play_days d where d.user_id = u.id and d.play_s > 0) as days,
           bt.n as fish_n, round(bt.kg, 1) as fish_kg
      from auth.users u
      left join public.profiles pr on pr.user_id = u.id
      left join public.wallets w on w.user_id = u.id
      left join public.board_tot bt on bt.user_id = u.id) x;
  return r;
end $$;
revoke all on function public.sf_admin_players() from public, anon;
grant execute on function public.sf_admin_players() to authenticated;
