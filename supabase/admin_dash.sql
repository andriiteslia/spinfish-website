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

-- 4.12 (3): the device of a sign-in (auth.sessions.user_agent — Supabase keeps it for every session): k — ios (the iPhone app),
-- android (the Android app: its WebView says «; wv)»), ios-web / android-web (a phone's browser: the test stand), web (a computer),
-- test (HeadlessChrome: the automatic checks); os — «iOS 18.7» / «Android 12»; model — Android's model, if the phone tells it.
create or replace function public.sf_admin_ua(p text) returns jsonb
language sql immutable set search_path = '' as $$
  select case when p is null then null else jsonb_build_object(
    'k', case when p ~* 'HeadlessChrome' then 'test'
              when p ~* 'iPhone|iPad' and p !~* 'Safari/' then 'ios'
              when p ~* 'iPhone|iPad' then 'ios-web'
              when p ~* 'Android' and p ~* '; wv\)' then 'android'
              when p ~* 'Android' then 'android-web'
              else 'web' end,
    'os', case when p ~* 'iPhone|iPad' then 'iOS' else 'Android ' || substring(p from 'Android ([0-9]+(?:\.[0-9]+)?)') end,   -- iOS: Safari freezes «OS 18_7» in every phone's line — no real version
    'model', case when p ~* 'Android' then nullif(nullif(trim(substring(p from 'Android [^;)]+; ([^;)]+?)(?: Build/[^;)]*)?[;)]')), 'K'), 'wv')
                  when p ~* 'iPad' then 'iPad' when p ~* 'iPhone' then 'iPhone' end) end
$$;
revoke all on function public.sf_admin_ua(text) from public, anon, authenticated;

-- each player's device: the latest sign-in session
create or replace function public.sf_admin_devs() returns table (user_id uuid, k text, os text, model text)
language sql stable security definer set search_path = '' as $$
  select x.user_id, x.d->>'k', x.d->>'os', x.d->>'model'
    from (select distinct on (s.user_id) s.user_id, public.sf_admin_ua(s.user_agent) d
            from auth.sessions s order by s.user_id, coalesce(s.refreshed_at, s.updated_at, s.created_at) desc) x
$$;
revoke all on function public.sf_admin_devs() from public, anon, authenticated;

-- 4.12 (4): robots — not players: autotests (HeadlessChrome), emulators (sdk_gphone…) and Google Play's pre-launch phones
-- (OnePlus8Pro on Android 11, a guest who has never caught a fish). The dashboard leaves them out of every number.
-- Also robots by network: a guest who has never caught a fish and signed in from Apple's (build checks of TestFlight /
-- App Review), Google's (Play pre-launch phones, crawlers) or Facebook's (link previews) networks.
-- A real person there who caught a fish or signed in with Apple / Google stays a player.
create or replace function public.sf_admin_bots() returns table (user_id uuid)
language sql stable security definer set search_path = '' as $$
  select d.user_id from public.sf_admin_devs() d join auth.users u on u.id = d.user_id
   where d.k = 'test' or d.model ~* '^sdk_gphone'
      or (d.model = 'OnePlus8Pro' and d.os = 'Android 11' and u.is_anonymous
          and not exists (select 1 from public.wallet_ledger l where l.user_id = d.user_id and l.k = 'fish' and l.ok))
      or (u.is_anonymous
          and exists (select 1 from auth.sessions s where s.user_id = d.user_id and s.ip::inet << any (array[
                '17.0.0.0/8', '139.178.128.0/17', '144.178.0.0/18',
                '66.249.64.0/19', '64.233.160.0/19', '74.125.0.0/16', '108.177.0.0/17', '142.250.0.0/15',
                '172.253.0.0/16', '209.85.128.0/17',
                '31.13.24.0/21', '31.13.64.0/18', '66.220.144.0/20', '69.63.176.0/20', '69.171.224.0/19',
                '157.240.0.0/16', '173.252.64.0/18']::inet[]))
          and not exists (select 1 from public.wallet_ledger l where l.user_id = d.user_id and l.k = 'fish' and l.ok))
$$;
revoke all on function public.sf_admin_bots() from public, anon, authenticated;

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
            from auth.users where id not in (select b.user_id from public.sf_admin_bots() b)),
    pd as (select user_id, day, play_s, water_s from public.play_days where day >= (select d from kd) - 59 and user_id not in (select b.user_id from public.sf_admin_bots() b)),
    fish as (select user_id, (created_at at time zone 'Europe/Kyiv')::date d,
                    op->>'sp' sp, op->>'lake' lake, coalesce((op->>'kg')::numeric, 0) kg
               from public.wallet_ledger
              where k = 'fish' and ok and created_at >= now() - interval '31 days' and user_id not in (select b.user_id from public.sf_admin_bots() b)),
    led as (select (created_at at time zone 'Europe/Kyiv')::date d, k, sum
              from public.wallet_ledger where ok and created_at >= now() - interval '31 days' and user_id not in (select b.user_id from public.sf_admin_bots() b)),
    ret as (
      select n, round(100.0 * count(*) filter (where back) / nullif(count(*), 0)) pct, count(*) cohort
        from (select x.n, u.id,
                     exists (select 1 from pd where pd.user_id = u.id and pd.day = u.d0 + x.n) back
                from u cross join (values (1), (7), (30)) x(n)
               where u.d0 + x.n < (select d from kd) and u.d0 >= (select d from kd) - 59) r
       group by n),
    today_time as (select p.user_id, p.play_s, p.water_s from pd p where p.day = (select d from kd) and p.play_s > 0),
    who as (select user_id, coalesce(nullif(nick, ''), '?') || '#' || lpad(coalesce(tag, 0)::text, 4, '0') nick from public.profiles),
    dv as (select * from public.sf_admin_devs() where user_id not in (select b.user_id from public.sf_admin_bots() b)),
    -- 10.12: the game's errors without the bots (Google / Apple test phones) — like everywhere on the dashboard
    ce as materialized (select c.* from public.client_errors c where c.day > (select d from kd) - 30
                           and c.user_id not in (select b.user_id from public.sf_admin_bots() b))
  select jsonb_build_object(
    'at', now(),
    'day', (select d from kd),
    'bots', (select count(*) from public.sf_admin_bots()),
    'devices', (select jsonb_object_agg(coalesce(k, '?'), n) from (select dv.k, count(*) n from dv group by dv.k) x),
    'devices_30', (select jsonb_object_agg(coalesce(k, '?'), n) from (select dv.k, count(*) n from dv where dv.user_id in (select user_id from pd where day > (select d from kd) - 30 and play_s > 0) group by dv.k) x),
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
       'top_all', (select jsonb_agg(x) from (select w.nick, sum(d.play_s) s from public.play_devices d left join who w using (user_id) where d.user_id not in (select b.user_id from public.sf_admin_bots() b) group by w.nick order by 2 desc limit 5) x)),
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
       'fish1', (select count(distinct user_id) from public.play_events where kind = 'fish1' and user_id not in (select b.user_id from public.sf_admin_bots() b)),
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
       'err_today', (select coalesce(sum(n), 0) from ce where day = (select d from kd)),
       'err_yday', (select coalesce(sum(n), 0) from ce where day = (select d from kd) - 1),
       'err_top', (select jsonb_agg(x) from (select left(msg, 90) msg, plat, ver, sum(n) n, count(distinct user_id) p, min(first_at) t0, max(last_at) t1 from ce where day > (select d from kd) - 7 group by 1, 2, 3 order by 4 desc, 7 desc limit 6) x),
       -- 25.12: every error of the 30 days (one row = a player, a day and an error), newest first — the «Усі помилки» list
       'err_all', (select jsonb_agg(x) from (select c.user_id u, w.nick, left(c.msg, 300) msg, left(c.src, 160) src, c.place, left(c.stack, 800) stack,
                     c.plat, c.ver, c.n, c.first_at t0, c.last_at t1
                     from ce c left join who w using (user_id) order by c.last_at desc nulls last limit 500) x),
       'sus', (select count(*) from public.wallets where sus is not null),
       'err_plat', (select jsonb_object_agg(coalesce(plat, '?'), n) from (select plat, sum(n) n from ce group by plat) x)),
    'langs', (select jsonb_object_agg(coalesce(lang, '?'), n) from (select lang, count(*) n from public.profiles where user_id not in (select b.user_id from public.sf_admin_bots() b) group by lang) x),
    'countries', (select jsonb_agg(x) from (select coalesce(cc, '?') cc, count(*) n from public.profiles where user_id not in (select b.user_id from public.sf_admin_bots() b) group by cc order by 2 desc limit 10) x),
    'versions', (select jsonb_agg(x) from (select game_version v, count(*) n from public.wallets where updated_at > now() - interval '7 days' and user_id not in (select b.user_id from public.sf_admin_bots() b) group by 1 order by 2 desc limit 6) x)
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_dash() from public, anon;
grant execute on function public.sf_admin_dash() to authenticated;

-- the players: e-mail and name (Google / Apple), nick#tag, kind, level, Luska, xp, time, fish, last day, push (the phones with a push token: ios / android)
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
           (select string_agg(distinct t.platform, ',') from public.push_tokens t where t.user_id = u.id) as push,
           dv.k as dev, dv.os, dv.model, u.id in (select b.user_id from public.sf_admin_bots() b) as bot,
           bt.n as fish_n, round(bt.kg, 1) as fish_kg
      from auth.users u
      left join public.profiles pr on pr.user_id = u.id
      left join public.wallets w on w.user_id = u.id
      left join public.board_tot bt on bt.user_id = u.id
      left join public.sf_admin_devs() dv on dv.user_id = u.id) x;
  return r;
end $$;
revoke all on function public.sf_admin_players() from public, anon;
grant execute on function public.sf_admin_players() to authenticated;

-- 4.12 (2): the numbers for a period the owner picks (today, yesterday, 7 / 14 / 30 days, 3 / 6 months, a year) and the same
-- period just before it (for the «compared with» line). Buckets: one day → hours, up to 92 days → days, longer → weeks (Kyiv).
-- Play time exists only by days (play_days), so the hourly view has no «players» bars — fish, Luska and new players have hours.
create or replace function public.sf_admin_range(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date; v_n integer; v_pf date; v_g text;
  v_t0 timestamptz; v_t1 timestamptz; v_p0 timestamptz;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  v_n  := v_to - v_from + 1;
  v_pf := v_from - v_n;
  v_g  := case when v_n = 1 then 'hour' when v_n <= 92 then 'day' else 'week' end;
  v_t0 := v_from::timestamp at time zone 'Europe/Kyiv';
  v_t1 := (v_to + 1)::timestamp at time zone 'Europe/Kyiv';
  v_p0 := v_pf::timestamp at time zone 'Europe/Kyiv';

  with
    b as (
      select to_char(x, 'YYYY-MM-DD"T"HH24') k from generate_series(v_from::timestamp, v_from::timestamp + interval '23 hours', interval '1 hour') x where v_g = 'hour'
      union all
      select to_char(x, 'YYYY-MM-DD') from generate_series(v_from::timestamp, v_to::timestamp, interval '1 day') x where v_g = 'day'
      union all
      select to_char(x, 'YYYY-MM-DD') from generate_series(date_trunc('week', v_from::timestamp), v_to::timestamp, interval '1 week') x where v_g = 'week'),
    u as (select id, is_anonymous anon, created_at, (created_at at time zone 'Europe/Kyiv')::date d0,
                 coalesce(raw_app_meta_data->'providers', '[]'::jsonb) prov,
                 case v_g when 'hour' then to_char(created_at at time zone 'Europe/Kyiv', 'YYYY-MM-DD"T"HH24')
                          when 'day'  then to_char(created_at at time zone 'Europe/Kyiv', 'YYYY-MM-DD')
                          else to_char(date_trunc('week', created_at at time zone 'Europe/Kyiv'), 'YYYY-MM-DD') end k
            from auth.users where id not in (select b.user_id from public.sf_admin_bots() b)),
    uc as (select * from u where created_at >= v_t0 and created_at < v_t1),
    pd as (select user_id, day, play_s, water_s, ses, plat,   -- 4.12 (5): sessions and the platform (099)
                  case v_g when 'day' then to_char(day, 'YYYY-MM-DD') when 'week' then to_char(date_trunc('week', day::timestamp), 'YYYY-MM-DD') end k
             from public.play_days where day between v_pf and v_to and play_s > 0 and user_id not in (select b.user_id from public.sf_admin_bots() b)),
    pdc as (select * from pd where day >= v_from),
    led as (select user_id, created_at, k op_k, sum, op,
                   case v_g when 'hour' then to_char(created_at at time zone 'Europe/Kyiv', 'YYYY-MM-DD"T"HH24')
                            when 'day'  then to_char(created_at at time zone 'Europe/Kyiv', 'YYYY-MM-DD')
                            else to_char(date_trunc('week', created_at at time zone 'Europe/Kyiv'), 'YYYY-MM-DD') end k
              from public.wallet_ledger where ok and created_at >= v_p0 and created_at < v_t1 and user_id not in (select b.user_id from public.sf_admin_bots() b)),
    ledc as (select * from led where created_at >= v_t0),
    fish as (select user_id, k, op->>'sp' sp, op->>'lake' lake, coalesce((op->>'kg')::numeric, 0) kg from ledc where op_k = 'fish'),
    act as (select distinct user_id from pdc),
    who as (select user_id, coalesce(nullif(nick, ''), '?') || '#' || lpad(coalesce(tag, 0)::text, 4, '0') nick from public.profiles),
    s_act as (select k, count(distinct user_id) n, round(avg(play_s) / 60.0, 1) m from pdc group by k),
    s_new as (select k, count(*) n from uc group by k),
    s_fish as (select k, count(*) n, round(sum(kg), 1) kg, count(distinct user_id) p from fish group by k),
    -- 16.12: rows whose balance jump their own sum does not explain (see 'chk')
    gp as (select user_id, at, g from (
             select user_id, created_at at, bal - lag(bal) over (partition by user_id order by created_at, seq) - case when ok then sum else 0 end g
               from public.wallet_ledger
              where created_at < v_t1 and bal is not null
                and user_id in (select distinct user_id from ledc)) q
            where at >= v_t0 and g <> 0),
    -- 16.12: stakes / battle payouts / contest fees and prizes only move Луска between players — not new and not gone;
    -- only the game's share (the battle fee, the contest cut — their net) counts as gone (or new, if a bucket pays out more)
    s_econ as (select k, coalesce(sum(sum) filter (where sum > 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')), 0) + greatest(0, coalesce(sum(sum) filter (where op_k in ('stake', 'battle', 'bback')), 0)) + greatest(0, coalesce(sum(sum) filter (where op_k in ('fjoin', 'fest')), 0)) i,
                         coalesce(-sum(sum) filter (where sum < 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')), 0) + greatest(0, -coalesce(sum(sum) filter (where op_k in ('stake', 'battle', 'bback')), 0)) + greatest(0, -coalesce(sum(sum) filter (where op_k in ('fjoin', 'fest')), 0)) o
                 from ledc group by k),
    ret as (
      select x.n, count(*) cohort, round(100.0 * count(*) filter (where exists (
               select 1 from public.play_days p where p.user_id = uc.id and p.day = uc.d0 + x.n and p.play_s > 0)) / nullif(count(*), 0)) pct
        from uc cross join (values (1), (7), (30)) x(n)
       where uc.d0 + x.n < v_today
       group by x.n),
    ptime as (select user_id, sum(play_s) s, sum(water_s) w, count(*) d from pdc group by user_id),
    dv as (select * from public.sf_admin_devs()),
    pp as (select pdc.user_id, pdc.k, coalesce(pdc.plat, case dv.k when 'ios' then 'ios' when 'android' then 'android' else 'web' end) pl
             from pdc left join dv using (user_id)),   -- the day's platform: what the game said (099), else the sign-in's device
    s_plat as (select k, count(distinct user_id) filter (where pl = 'ios') i, count(distinct user_id) filter (where pl = 'android') a,
                      count(distinct user_id) filter (where pl = 'web') w from pp group by k),
    s_ses as (select k, sum(ses) n from pdc group by k)
  select jsonb_build_object(
    'at', now(), 'from', v_from, 'to', v_to, 'days', v_n, 'g', v_g, 'pfrom', v_pf, 'pto', v_from - 1, 'today', v_today,
    'series', (select coalesce(jsonb_agg(jsonb_build_object(
        'k', b.k, 'act', a.n, 'min', a.m, 'new', coalesce(nw.n, 0), 'fish', coalesce(f.n, 0), 'kg', coalesce(f.kg, 0),
        'anglers', coalesce(f.p, 0), 'in', coalesce(e.i, 0), 'out', coalesce(e.o, 0),
        'ios', pl.i, 'and', pl.a, 'web', pl.w, 'ses', ss.n) order by b.k), '[]'::jsonb)
        from b left join s_act a on a.k = b.k left join s_new nw on nw.k = b.k left join s_fish f on f.k = b.k left join s_econ e on e.k = b.k
               left join s_plat pl on pl.k = b.k left join s_ses ss on ss.k = b.k),
    'aud', jsonb_build_object(
       'bots', (select count(distinct p.user_id) from public.play_days p join public.sf_admin_bots() b using (user_id) where p.day between v_from and v_to and p.play_s > 0),
       'active', (select count(*) from act),
       'active_prev', (select count(distinct user_id) from pd where day < v_from),
       'dau_avg', round((select count(*) from pdc)::numeric / v_n, 1),
       'dau_avg_prev', round((select count(*) from pd where day < v_from)::numeric / v_n, 1),
       'new', (select count(*) from uc),
       'new_prev', (select count(*) from u where created_at >= v_p0 and created_at < v_t0),
       'new_guest', (select count(*) from uc where anon),
       'new_google', (select count(*) from uc where prov ? 'google'),
       'new_apple', (select count(*) from uc where prov ? 'apple'),
       'returning', (select count(*) from act a join u on u.id = a.user_id where u.created_at < v_t0),
       'langs', (select jsonb_object_agg(coalesce(lang, '?'), n) from (select p.lang, count(*) n from act a join public.profiles p using (user_id) group by p.lang) x),
       'versions', (select jsonb_agg(x) from (select w.game_version v, count(*) n from act a join public.wallets w using (user_id) group by 1 order by 2 desc limit 8) x),
       'ios_push', (select count(distinct t.user_id) from act a join public.push_tokens t using (user_id) where t.platform = 'ios'),
       'android_push', (select count(distinct t.user_id) from act a join public.push_tokens t using (user_id) where t.platform = 'android'),
       'dev', (select jsonb_object_agg(coalesce(k, '?'), n) from (select dv.k, count(*) n from act a join dv using (user_id) group by dv.k) x),
       'plat', (select jsonb_build_object('ios', count(distinct user_id) filter (where pl = 'ios'), 'android', count(distinct user_id) filter (where pl = 'android'),
                  'web', count(distinct user_id) filter (where pl = 'web')) from pp),
       'dev_new', (select jsonb_object_agg(coalesce(k, '?'), n) from (select dv.k, count(*) n from uc join dv on dv.user_id = uc.id group by dv.k) x),
       'os', (select jsonb_agg(x) from (select dv.os, dv.k, count(*) n from act a join dv using (user_id) where dv.k in ('ios', 'android') and dv.os is not null group by 1, 2 order by 3 desc limit 10) x),
       'models', (select jsonb_agg(x) from (select dv.model, count(*) n from act a join dv using (user_id) where dv.k = 'android' and dv.model is not null group by 1 order by 2 desc limit 10) x)),
    'retention', jsonb_build_object(
       'cohort', (select count(*) from uc),
       'd', (select jsonb_object_agg('d' || n, jsonb_build_object('pct', pct, 'n', cohort)) from ret),
       'fish1', (select count(*) from uc where exists (select 1 from public.play_events e where e.user_id = uc.id and e.kind = 'fish1')),
       'lvl5', (select count(*) from uc join public.wallets w on w.user_id = uc.id where w.lvl >= 5),
       'lvl10', (select count(*) from uc join public.wallets w on w.user_id = uc.id where w.lvl >= 10),
       'linked', (select count(*) from uc where not anon),
       'days2', (select count(*) from uc where (select count(*) from public.play_days p where p.user_id = uc.id and p.play_s > 0) >= 2)),
    'time', jsonb_build_object(
       'avg_min', (select round(avg(play_s) / 60.0, 1) from pdc),
       'med_min', (select round(((percentile_cont(0.5) within group (order by play_s)) / 60.0)::numeric, 1) from pdc),
       'avg_prev_min', (select round(avg(play_s) / 60.0, 1) from pd where day < v_from),
       'per_user_min', (select round(avg(s) / 60.0, 1) from ptime),
       'days_per_user', (select round(avg(d), 1) from ptime),
       'water_share', (select round(100.0 * sum(water_s) / nullif(sum(play_s), 0)) from pdc),
       'total_h', (select round(coalesce(sum(play_s), 0) / 3600.0) from pdc),
       'ses', (select coalesce(sum(ses), 0) from pdc),
       'ses_users', (select count(distinct user_id) from pdc where ses > 0),
       'ses_per_day', (select round(avg(ses), 1) from pdc where ses > 0),
       'ses_min', (select round(sum(play_s) / 60.0 / nullif(sum(ses), 0), 1) from pdc where ses > 0),
       'ses_per_day_prev', (select round(avg(ses), 1) from pd where day < v_from and ses > 0),
       'top', (select jsonb_agg(x) from (select w.nick, t.s, t.d from ptime t left join who w using (user_id) order by t.s desc limit 10) x),
       'low', (select jsonb_agg(x) from (select w.nick, t.s, t.d from ptime t left join who w using (user_id) order by t.s asc limit 5) x)),
    'fish', jsonb_build_object(
       'anglers', (select count(distinct user_id) from fish),
       'n', (select count(*) from fish),
       'kg', (select round(coalesce(sum(kg), 0), 1) from fish),
       'n_prev', (select count(*) from led where op_k = 'fish' and created_at < v_t0),
       'kg_prev', (select round(coalesce(sum(coalesce((op->>'kg')::numeric, 0)), 0), 1) from led where op_k = 'fish' and created_at < v_t0),
       'species', (select jsonb_agg(x) from (select sp, count(*) n, round(sum(kg), 1) kg from fish group by sp order by 2 desc limit 10) x),
       'lakes', (select jsonb_agg(x) from (select lake, count(*) n, count(distinct user_id) p from fish group by lake order by 2 desc limit 12) x),
       'big', (select jsonb_agg(x) from (select f.sp, f.kg, f.lake, w.nick from fish f left join who w using (user_id) order by f.kg desc limit 5) x)),
    'econ', jsonb_build_object(
       'bal', (select coalesce(sum(bal), 0) from public.wallets),
       'in', (select coalesce(sum(sum) filter (where sum > 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')), 0) + greatest(0, coalesce(sum(sum) filter (where op_k in ('stake', 'battle', 'bback')), 0)) + greatest(0, coalesce(sum(sum) filter (where op_k in ('fjoin', 'fest')), 0)) from ledc),
       'out', (select coalesce(-sum(sum) filter (where sum < 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')), 0) + greatest(0, -coalesce(sum(sum) filter (where op_k in ('stake', 'battle', 'bback')), 0)) + greatest(0, -coalesce(sum(sum) filter (where op_k in ('fjoin', 'fest')), 0)) from ledc),
       'in_prev', (select coalesce(sum(sum) filter (where sum > 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')), 0) + greatest(0, coalesce(sum(sum) filter (where op_k in ('stake', 'battle', 'bback')), 0)) + greatest(0, coalesce(sum(sum) filter (where op_k in ('fjoin', 'fest')), 0)) from led where created_at < v_t0),
       'out_prev', (select coalesce(-sum(sum) filter (where sum < 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')), 0) + greatest(0, -coalesce(sum(sum) filter (where op_k in ('stake', 'battle', 'bback')), 0)) + greatest(0, -coalesce(sum(sum) filter (where op_k in ('fjoin', 'fest')), 0)) from led where created_at < v_t0),
       'spenders', (select count(distinct user_id) from ledc where sum < 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest')),
       'by_k', (select jsonb_agg(x) from (
                  select case when op_k = 'tackle' and op->>'item' = 'frames' then 'frames'   -- 30.12: унікальні речі — окремими рядками
                              when op_k = 'tackle' and op->>'item' in ('edspin', 'er4000', 'epe12', 'edcast', 'em200', 'epe20') then 'edition'
                              when op_k in ('fix', 'rodfix') and op->>'item' in ('edspin', 'er4000', 'epe12', 'edcast', 'em200', 'epe20') then 'edfix'
                              else op_k end k, sum(sum) s, count(*) n from ledc where sum <> 0 and op_k not in ('stake', 'battle', 'bback', 'fjoin', 'fest') group by 1
                  union all select 'bfee', sum(sum), count(*) filter (where op_k = 'stake') from ledc where op_k in ('stake', 'battle', 'bback') having sum(sum) <> 0
                  union all select 'fcut', sum(sum), count(*) filter (where op_k = 'fjoin') from ledc where op_k in ('fjoin', 'fest') having sum(sum) <> 0
                  order by 2 desc) x),
       -- 16.12: between players — battles started in the period (sf_battle_pay: refunds, the winner's bank less the fee) and
       -- the contests' fees and prizes in the period
       'xfer', (select jsonb_build_object(
                  'bt_n', count(*), 'bt_staked', coalesce(sum(st), 0), 'bt_back', coalesce(sum(st) filter (where state = 'gone'), 0),
                  'bt_played', coalesce(sum(st) filter (where state = 'done'), 0), 'bt_paid', coalesce(sum(pay) filter (where state = 'done'), 0),
                  'bt_open', coalesce(sum(st) filter (where state not in ('done', 'gone')), 0),
                  'f_fee', (select coalesce(-sum(sum), 0) from ledc where op_k = 'fjoin'), 'f_prize', (select coalesce(sum(sum), 0) from ledc where op_k = 'fest'))
                  from (select x.state, x.stake * ((case when x.a_paid then 1 else 0 end) + (case when coalesce(x.b_paid, false) then 1 else 0 end)) st,
                               public.sf_battle_pay(x, x.a) + case when x.b is null then 0 else public.sf_battle_pay(x, x.b) end pay
                          from public.battles x where x.created_at >= v_t0 and x.created_at < v_t1
                           and x.a not in (select b.user_id from public.sf_admin_bots() b)) y),
       -- 16.12: balance check — every ledger row keeps the balance after it (bal); a jump in bal that its own sum does not
       -- explain was made outside the ledger (a hand correction in the base): these must be zero
       'chk', (select jsonb_build_object('led', (select coalesce(sum(sum), 0) from ledc), 'off', coalesce(sum(g), 0), 'off_n', count(*),
                  'rows', (select jsonb_agg(z) from (select w.nick, g.at, g.g from gp g left join who w using (user_id) order by abs(g.g) desc limit 5) z))
                 from gp))
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_range(date, date) from public, anon;
grant execute on function public.sf_admin_range(date, date) to authenticated;

-- 5.12: lures and tackle for a period — what they catch with and what they buy (the «Снасті й приманки» page and the partner
-- report). From wallet_ledger: fish (op.lure «id|size», op.kit «rod|reel|line», op.sp, op.kg; a trophy — kg ≥ rules.fish[sp].tk),
-- buy (op.lure, size, col, n; −sum = Luska), tackle (op.item; −sum). Robots out (sf_admin_bots). The same period before it — for
-- each lure's «was». p_brands {"Select": ["jarvis", …]} — the same numbers for a group of lures (players counted once). Reads only.
create or replace function public.sf_admin_gear(p_from date, p_to date, p_brands jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date; v_n integer; v_t0 timestamptz; v_t1 timestamptz; v_p0 timestamptz;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  v_n  := v_to - v_from + 1;
  v_t0 := v_from::timestamp at time zone 'Europe/Kyiv';
  v_t1 := (v_to + 1)::timestamp at time zone 'Europe/Kyiv';
  v_p0 := (v_from - v_n)::timestamp at time zone 'Europe/Kyiv';

  with
    rl as (select c.rules->'fish' f from public.server_config c where c.id = 1),
    led as (select l.user_id, l.created_at, l.k, l.sum, l.op from public.wallet_ledger l
             where l.ok and l.k in ('fish', 'buy', 'tackle') and l.created_at >= v_p0 and l.created_at < v_t1
               and l.user_id not in (select b.user_id from public.sf_admin_bots() b)),
    fish as (select user_id, split_part(op->>'lure', '|', 1) lure, nullif(split_part(op->>'lure', '|', 2), '') size,
                    op->>'sp' sp, op->>'lake' lake, coalesce((op->>'kg')::numeric, 0) kg,
                    split_part(op->>'kit', '|', 1) rod, split_part(op->>'kit', '|', 2) reel, split_part(op->>'kit', '|', 3) line,
                    coalesce((op->>'kg')::numeric, 0) >= coalesce(((select f from rl)->(op->>'sp')->>'tk')::numeric, 1e9) tr
               from led where k = 'fish' and created_at >= v_t0),
    fprev as (select split_part(op->>'lure', '|', 1) lure, count(*) n from led where k = 'fish' and created_at < v_t0 group by 1),
    buy as (select user_id, op->>'lure' lure, op->>'size' size, op->>'col' col, coalesce((op->>'n')::int, 1) n, -sum su
              from led where k = 'buy' and created_at >= v_t0 and op->>'lure' is not null),
    tk as (select user_id, op->>'item' item, -sum su from led where k = 'tackle' and created_at >= v_t0 and op->>'item' is not null)
  select jsonb_build_object(
    'at', now(), 'from', v_from, 'to', v_to, 'days', v_n, 'today', v_today,
    'fish', (select count(*) from fish), 'anglers', (select count(distinct user_id) from fish), 'kg', (select round(coalesce(sum(kg), 0)) from fish),
    'trophies', (select count(*) from fish where tr),
    'bought', (select coalesce(sum(n), 0) from buy), 'buyers', (select count(distinct user_id) from buy), 'buy_su', (select coalesce(sum(su), 0) from buy),
    'tackle_su', (select coalesce(sum(su), 0) from tk),
    'lures', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
        select lure id, count(*) n, round(sum(kg), 1) kg, count(distinct user_id) p, count(*) filter (where tr) tr, max(kg) best,
               (select fp.n from fprev fp where fp.lure = fish.lure) n_prev,
               (select jsonb_agg(y) from (select f2.sp, count(*) n from fish f2 where f2.lure = fish.lure group by f2.sp order by 2 desc limit 5) y) sp,
               (select jsonb_agg(y) from (select f2.size, count(*) n from fish f2 where f2.lure = fish.lure and f2.size is not null group by f2.size order by 2 desc limit 3) y) sizes,
               (select jsonb_agg(y) from (select f2.lake, count(*) n from fish f2 where f2.lure = fish.lure group by f2.lake order by 2 desc limit 5) y) lakes
          from fish where lure <> '' group by lure) x),
    'buys', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
        select lure id, sum(n) n, count(distinct user_id) p, sum(su) su,
               (select jsonb_agg(y) from (select b2.col, sum(b2.n) n from buy b2 where b2.lure = buy.lure and b2.col is not null group by b2.col order by 2 desc limit 4) y) cols,
               (select jsonb_agg(y) from (select b2.size, sum(b2.n) n from buy b2 where b2.lure = buy.lure and b2.size is not null group by b2.size order by 2 desc limit 3) y) sizes
          from buy group by lure) x),
    'rods', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (select rod id, count(*) n, round(sum(kg), 1) kg, count(distinct user_id) p, count(*) filter (where tr) tr from fish where rod <> '' group by rod) x),
    'reels', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (select reel id, count(*) n, round(sum(kg), 1) kg, count(distinct user_id) p, count(*) filter (where tr) tr from fish where reel <> '' group by reel) x),
    'lines', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (select line id, count(*) n, round(sum(kg), 1) kg, count(distinct user_id) p, count(*) filter (where tr) tr from fish where line <> '' group by line) x),
    'tackle', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (select item id, count(*) n, count(distinct user_id) p, sum(su) su from tk group by item) x),
    'brands', (select coalesce(jsonb_object_agg(g.key, jsonb_build_object(
        'n', (select count(*) from fish where fish.lure in (select jsonb_array_elements_text(g.value))),
        'kg', (select round(coalesce(sum(kg), 0), 1) from fish where fish.lure in (select jsonb_array_elements_text(g.value))),
        'p', (select count(distinct user_id) from fish where fish.lure in (select jsonb_array_elements_text(g.value))),
        'tr', (select count(*) from fish where tr and fish.lure in (select jsonb_array_elements_text(g.value))),
        'n_prev', (select coalesce(sum(fp.n), 0) from fprev fp where fp.lure in (select jsonb_array_elements_text(g.value))),
        'bought', (select coalesce(sum(n), 0) from buy where buy.lure in (select jsonb_array_elements_text(g.value))),
        'buyers', (select count(distinct user_id) from buy where buy.lure in (select jsonb_array_elements_text(g.value))),
        'sp', (select jsonb_agg(y) from (select sp, count(*) n from fish where fish.lure in (select jsonb_array_elements_text(g.value)) group by sp order by 2 desc limit 6) y),
        'lakes', (select jsonb_agg(y) from (select lake, count(*) n from fish where fish.lure in (select jsonb_array_elements_text(g.value)) group by lake order by 2 desc limit 6) y))), '{}'::jsonb)
      from jsonb_each(case when jsonb_typeof(p_brands) = 'object' then p_brands else '{}'::jsonb end) g where jsonb_typeof(g.value) = 'array')
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_gear(date, date, jsonb) from public, anon;
grant execute on function public.sf_admin_gear(date, date, jsonb) to authenticated;

-- 6.12: waters for a period — the «Водойми» page. Fish (op.lake, kg, sp; a trophy — kg ≥ rules.fish[sp].tk) and the Luska of the
-- sales made in the period (sell op.fid → the fish's ledger row → its lake). p_map {"rhine": "de", …} — the lake's country (from
-- the page; a lake not in it — «ua»): the countries count each player once. The same period before it — each lake's «was».
-- Robots out (sf_admin_bots). Reads only.
create or replace function public.sf_admin_lakes(p_from date, p_to date, p_map jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date; v_n integer; v_t0 timestamptz; v_t1 timestamptz; v_p0 timestamptz;
  v_map jsonb := case when jsonb_typeof(p_map) = 'object' then p_map else '{}'::jsonb end;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  v_n  := v_to - v_from + 1;
  v_t0 := v_from::timestamp at time zone 'Europe/Kyiv';
  v_t1 := (v_to + 1)::timestamp at time zone 'Europe/Kyiv';
  v_p0 := (v_from - v_n)::timestamp at time zone 'Europe/Kyiv';

  with
    rl as (select c.rules->'fish' f from public.server_config c where c.id = 1),
    bots as (select b.user_id from public.sf_admin_bots() b),
    fish as (select l.user_id, l.op->>'lake' lake, l.op->>'sp' sp, coalesce((l.op->>'kg')::numeric, 0) kg, l.created_at >= v_t0 cur,
                    coalesce((l.op->>'kg')::numeric, 0) >= coalesce(((select f from rl)->(l.op->>'sp')->>'tk')::numeric, 1e9) tr
               from public.wallet_ledger l
              where l.ok and l.k = 'fish' and l.created_at >= v_p0 and l.created_at < v_t1 and l.op->>'lake' is not null
                and l.user_id not in (select user_id from bots)),
    cur as (select f.*, coalesce(v_map->>f.lake, 'ua') cc from fish f where f.cur),
    sold as (select f.op->>'lake' lake, s.user_id, s.sum su
               from public.wallet_ledger s join public.wallet_ledger f on f.user_id = s.user_id and f.id = s.op->>'fid' and f.k = 'fish'
              where s.ok and s.k = 'sell' and s.created_at >= v_t0 and s.created_at < v_t1 and s.user_id not in (select user_id from bots)),
    sl as (select lake, sum(su) su, count(*) n from sold group by lake)
  select jsonb_build_object(
    'at', now(), 'from', v_from, 'to', v_to, 'days', v_n, 'today', v_today,
    'fish', (select count(*) from cur), 'anglers', (select count(distinct user_id) from cur), 'kg', (select round(coalesce(sum(kg), 0)) from cur),
    'su', (select coalesce(sum(su), 0) from sold),
    'lakes', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
        select c.lake id, count(*) n, count(distinct c.user_id) p, round(sum(c.kg), 1) kg, count(*) filter (where c.tr) tr, max(c.kg) best,
               coalesce((select sl.su from sl where sl.lake = c.lake), 0) su, coalesce((select sl.n from sl where sl.lake = c.lake), 0) sold,
               (select count(*) from fish f2 where not f2.cur and f2.lake = c.lake) n_prev,
               (select jsonb_agg(y) from (select c2.sp, count(*) n from cur c2 where c2.lake = c.lake group by c2.sp order by 2 desc limit 3) y) sp
          from cur c group by c.lake) x),
    'countries', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
        select c.cc, count(*) n, count(distinct c.user_id) p, round(sum(c.kg)) kg,
               (select coalesce(sum(s.su), 0) from sold s where coalesce(v_map->>s.lake, 'ua') = c.cc) su,
               (select count(*) from fish f2 where not f2.cur and coalesce(v_map->>f2.lake, 'ua') = c.cc) n_prev
          from cur c group by c.cc) x)
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_lakes(date, date, jsonb) from public, anon;
grant execute on function public.sf_admin_lakes(date, date, jsonb) to authenticated;

-- 6.12: who is in the game right now — the «Водойми» page, every 30 s. In the game: the device sent its play time within 150 s
-- (add_play — about once a minute while the player touches the screen; play_devices.updated_at); on the water: profiles.water_at
-- within 150 s (the same as the friends' «онлайн»). The country — profiles.cc (none — «ua»), the lake — profiles.water_lake.
-- Robots out. Reads only; no names (who — only account ids, for the dots in «Гравці»).
create or replace function public.sf_admin_online() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare r jsonb;
begin
  perform public.sf_admin_check();
  with
    d as (select pd.user_id, max(pd.updated_at) at, (array_agg(pd.plat order by pd.updated_at desc))[1] plat
            from public.play_devices pd where pd.updated_at > now() - interval '150 seconds'
             and pd.user_id not in (select b.user_id from public.sf_admin_bots() b) group by pd.user_id),
    o as (select d.user_id, coalesce(d.plat, 'web') plat, coalesce(p.cc, 'ua') cc,
                 case when p.water_at > now() - interval '150 seconds' then p.water_lake end lake
            from d left join public.profiles p on p.user_id = d.user_id)
  select jsonb_build_object('at', now(), 'n', (select count(*) from o), 'water', (select count(*) from o where lake is not null),
    'plat', (select coalesce(jsonb_object_agg(plat, n), '{}'::jsonb) from (select plat, count(*) n from o group by plat) x),
    'cc', (select coalesce(jsonb_object_agg(cc, n), '{}'::jsonb) from (select cc, count(*) n from o group by cc) x),
    'lakes', (select coalesce(jsonb_object_agg(lake, n), '{}'::jsonb) from (select lake, count(*) n from o where lake is not null group by lake) x),
    'who', (select coalesce(jsonb_object_agg(user_id, coalesce(lake, '')), '{}'::jsonb) from o))   -- 6.12: хто саме (id → водойма або «») — для крапок у «Гравцях»
  into r;
  return r;
end $$;
revoke all on function public.sf_admin_online() from public, anon;
grant execute on function public.sf_admin_online() to authenticated;

-- 7.12: Луска packs bought for real money — the «Покупки» page. Every purchase of the period (by paid_at, Kyiv days), tests too
-- (the page counts them aside): store, pack, buyer's currency, total (with VAT), tax, revenue (the developer's, from Google — after
-- the store's commission and the tax), country, the order's state, NBU rates of the day (rate_uah — UAH per unit of the currency,
-- rate_usd — UAH per USD), refunded (ostate REFUNDED / voided_at). No tokens or order numbers. Reads only.
create or replace function public.sf_admin_buys(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date; v_t0 timestamptz; v_t1 timestamptz;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  v_t0 := v_from::timestamp at time zone 'Europe/Kyiv';
  v_t1 := (v_to + 1)::timestamp at time zone 'Europe/Kyiv';
  select jsonb_build_object('at', now(), 'from', v_from, 'to', v_to, 'days', v_to - v_from + 1, 'today', v_today,
    'rows', coalesce(jsonb_agg(jsonb_build_object(
      'u', i.user_id, 'store', i.store, 'product', i.product, 'state', i.state, 'test', i.test, 'at', coalesce(i.paid_at, i.at),
      'cur', i.currency, 'total', i.total, 'tax', i.tax, 'rev', i.revenue, 'cc', i.country, 'ostate', i.ostate,
      'ru', i.rate_uah, 'rd', i.rate_usd, 'money', i.money_at is not null,
      'back', (i.voided_at is not null or i.ostate = 'REFUNDED'), 'reason', i.void_reason) order by coalesce(i.paid_at, i.at)), '[]'::jsonb))
    into r
    from public.iap_receipts i
   where coalesce(i.paid_at, i.at) >= v_t0 and coalesce(i.paid_at, i.at) < v_t1;
  return r;
end $$;
revoke all on function public.sf_admin_buys(date, date) from public, anon;
grant execute on function public.sf_admin_buys(date, date) to authenticated;

-- 11.12: «Шлях до покупки» — the steps in the shop of Луска from the game (shop_events, SQL 123 of the game), the period's
-- Kyiv days, without the bots; per player, button, step, pack and code (the player — a short hash, no id). The page counts.
create or replace function public.sf_admin_shop(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  select jsonb_build_object('at', now(), 'from', v_from, 'to', v_to,
    'since', (select min(day) from public.shop_events),
    'rows', coalesce(jsonb_agg(jsonb_build_object('u', x.u, 's', x.src, 'e', x.step, 'p', x.pack, 'c', x.code, 'n', x.n,
                                                  't0', x.t0, 't1', x.t1, 'pl', x.plat)), '[]'::jsonb))
    into r
    from (select left(md5(e.user_id::text), 10) u, e.src, e.step, e.pack, e.code, sum(e.n)::int n,
                 min(e.first_at) t0, max(e.last_at) t1, max(e.plat) plat
            from public.shop_events e
           where e.day between v_from and v_to
             and e.user_id not in (select b.user_id from public.sf_admin_bots() b)
           group by 1, 2, 3, 4, 5) x;
  return r;
end $$;
revoke all on function public.sf_admin_shop(date, date) from public, anon;
grant execute on function public.sf_admin_shop(date, date) to authenticated;

-- 12.12: UX and money metrics (Андрій 11.12, the GameAnalytics list + «Шлях гравця»). Bots excluded, Kyiv days.
-- fix — fixed windows for «Огляд» (today, 7, 30 days): stickiness (DAU / MAU), weekly churn, back after a pause;
-- the rest — the chosen period: purchases (payers, ARPU / ARPPU, repeat, the first purchase), revenue per newcomer by
-- the week they came, newcomers (the first fish, no fish on day 1), guest → account, play hours to each level, who left
-- (not played 7+ days: level, Луска, the last lake), what they play, battles, pushes and playing the next day, minutes between
-- fish by lake, empty days on the water, errors by version and per 100 sessions. Only numbers; no ids, nicks or e-mails.
create or replace function public.sf_admin_ux(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  with
    bot as materialized (select b.user_id from public.sf_admin_bots() b),
    pd as materialized (select d.user_id, d.day, d.play_s, d.water_s, d.ses from public.play_days d
                         where d.play_s > 0 and d.user_id not in (select user_id from bot)),
    act as (select distinct user_id from pd where day between v_from and v_to),
    acc as materialized (select u.id user_id, (u.created_at at time zone 'Europe/Kyiv')::date d0, u.created_at, u.is_anonymous anon
                           from auth.users u where u.id not in (select user_id from bot)),
    fish as materialized (select l.user_id, case when l.day ~ '^\d{4}-\d{2}-\d{2}$' then l.day::date else (l.created_at at time zone 'Europe/Kyiv')::date end as day, l.created_at,
                                 l.op->>'lake' lake, (l.op->>'t')::bigint t
                            from public.wallet_ledger l where l.k = 'fish' and l.ok and l.user_id not in (select user_id from bot)),
    buy as materialized (select i.user_id, i.paid_at, (i.paid_at at time zone 'Europe/Kyiv')::date d,
                                coalesce(i.total, 0) * coalesce(i.rate_uah, 0) uah,
                                coalesce(i.total, 0) * coalesce(i.rate_uah, 0) / nullif(i.rate_usd, 0) usd
                           from public.iap_receipts i
                          where not i.test and i.state = 'ok' and i.voided_at is null and coalesce(i.ostate, '') <> 'REFUNDED'
                            and i.user_id not in (select user_id from bot)),
    newb as (select a.* from acc a where a.d0 between v_from and v_to and exists (select 1 from pd where pd.user_id = a.user_id)),
    lastd as (select user_id, max(day) d from pd group by user_id),
    gone as (select l.user_id, l.d, w.lvl, w.bal, p.water_lake from lastd l
               left join public.wallets w on w.user_id = l.user_id left join public.profiles p on p.user_id = l.user_id
              where l.d between v_from and least(v_to, v_today - 7))
  select jsonb_build_object('at', now(), 'from', v_from, 'to', v_to,
    'fix', jsonb_build_object(
      'dau7', (select round(avg(c), 1) from (select day, count(distinct user_id) c from pd where day > v_today - 7 group by day) x),
      'mau', (select count(distinct user_id) from pd where day > v_today - 30),
      'wk_prev', (select count(distinct user_id) from pd where day between v_today - 13 and v_today - 7),
      'wk_lost', (select count(distinct user_id) from pd where day between v_today - 13 and v_today - 7
                    and user_id not in (select user_id from pd where day > v_today - 7)),
      'back7', (select count(distinct a.user_id) from pd a where a.day > v_today - 7
                  and exists (select 1 from pd p where p.user_id = a.user_id and p.day < a.day)
                  and not exists (select 1 from pd p where p.user_id = a.user_id and p.day < a.day and p.day >= a.day - 7)),
      'pay30', (select count(distinct user_id) from buy where d > v_today - 30),
      'act30', (select count(distinct user_id) from pd where day > v_today - 30)),
    'act', (select count(*) from act),
    'back', (select count(distinct a.user_id) from pd a where a.day between v_from and v_to
               and exists (select 1 from pd p where p.user_id = a.user_id and p.day < a.day)
               and not exists (select 1 from pd p where p.user_id = a.user_id and p.day < a.day and p.day >= a.day - 7)),
    'pay', (select jsonb_build_object('payers', count(distinct user_id), 'n', count(*), 'uah', round(sum(uah)::numeric, 2), 'usd', round(sum(usd)::numeric, 2),
              'repeat', (select count(*) from (select user_id from buy where d between v_from and v_to group by 1 having count(*) > 1) x))
              from buy where d between v_from and v_to),
    'first', (select jsonb_build_object('n', count(*),
                'days', round((percentile_cont(0.5) within group (order by extract(epoch from f.paid_at - a.created_at)) / 86400)::numeric, 1),
                'lvl', percentile_cont(0.5) within group (order by f.lvl))
                from (select b.user_id, min(b.paid_at) paid_at,
                             (select max(e.val::int) from public.play_events e where e.user_id = b.user_id and e.kind = 'level' and e.val ~ '^\d+$' and e.at <= min(b.paid_at)) lvl
                        from buy b group by b.user_id) f join acc a using (user_id)
               where (f.paid_at at time zone 'Europe/Kyiv')::date between v_from and v_to),
    'coh', (select coalesce(jsonb_agg(x order by x.wk desc), '[]') from (
              select date_trunc('week', a.d0)::date wk, count(*) n,
                     count(*) filter (where exists (select 1 from pd where pd.user_id = a.user_id and pd.day > v_today - 7)) now7,
                     count(*) filter (where exists (select 1 from buy where buy.user_id = a.user_id)) payers,
                     round(coalesce(sum((select sum(uah) from buy where buy.user_id = a.user_id)), 0)::numeric, 2) uah,
                     round(coalesce(sum((select sum(usd) from buy where buy.user_id = a.user_id)), 0)::numeric, 2) usd
                from newb a group by 1 order by 1 desc limit 12) x),
    'nov', (select jsonb_build_object('n', count(*),
              'fish1', (select percentile_cont(0.5) within group (order by e.play_s) from public.play_events e where e.kind = 'fish1' and e.user_id in (select user_id from newb)),
              'got1', (select count(*) from public.play_events e where e.kind = 'fish1' and e.user_id in (select user_id from newb)),
              'nofish1', count(*) filter (where not exists (select 1 from fish f where f.user_id = n.user_id
                                         and f.day = (select min(day) from pd where pd.user_id = n.user_id))))
              from newb n),
    'acct', (select jsonb_build_object('n', count(*), 'linked', count(*) filter (where not n.anon),
              'fishAt', (select percentile_cont(0.5) within group (order by c) from (
                  select (select count(*) from fish f where f.user_id = n2.user_id and f.created_at < i.at) c
                    from newb n2 join lateral (select min(x.created_at) as at from auth.identities x where x.user_id = n2.user_id and x.provider in ('google', 'apple')) i on i.at is not null
                   where not n2.anon) y))
              from newb n),
    'lvl', (select coalesce(jsonb_agg(x order by x.lv), '[]') from (
              select e.val::int lv, count(distinct e.user_id) n, round(percentile_cont(0.5) within group (order by e.play_s)) s
                from public.play_events e where e.kind = 'level' and e.val ~ '^\d+$' and e.user_id not in (select user_id from bot)
                 and (e.at at time zone 'Europe/Kyiv')::date between v_from and v_to group by 1) x),
    'gone', (select coalesce(jsonb_agg(x order by x.b), '[]') from (
              select case when coalesce(lvl, 1) <= 2 then 1 when lvl <= 5 then 3 when lvl <= 10 then 6 when lvl <= 20 then 11 else 21 end b,
                     count(*) n, round(percentile_cont(0.5) within group (order by coalesce(bal, 0))) bal,
                     mode() within group (order by water_lake) lake
                from gone group by 1) x),
    'feat', jsonb_build_object(
      'battle', (select count(distinct u) from (select a u from public.battles where (created_at at time zone 'Europe/Kyiv')::date between v_from and v_to
                                                 union select b from public.battles where b_paid and (created_at at time zone 'Europe/Kyiv')::date between v_from and v_to) x where u in (select user_id from act)),
      'fest', (select count(distinct user_id) from public.fest_entries where day between v_from and v_to and user_id in (select user_id from act)),
      'friends', (select count(*) from act where exists (select 1 from public.friends f where f.a = act.user_id or f.b = act.user_id)),
      'invite', (select count(distinct inviter) from public.invites where inviter in (select user_id from act)),
      'fly', (select count(distinct user_id) from public.wallet_ledger where k in ('fly', 'flyp', 'flypass') and case when day ~ '^\d{4}-\d{2}-\d{2}$' then day::date else (created_at at time zone 'Europe/Kyiv')::date end between v_from and v_to and user_id in (select user_id from act)),
      'lure', (select count(distinct user_id) from public.wallet_ledger where k = 'buy' and case when day ~ '^\d{4}-\d{2}-\d{2}$' then day::date else (created_at at time zone 'Europe/Kyiv')::date end between v_from and v_to and user_id in (select user_id from act)),
      'fix', (select count(distinct user_id) from public.wallet_ledger where k in ('fix', 'rodfix') and case when day ~ '^\d{4}-\d{2}-\d{2}$' then day::date else (created_at at time zone 'Europe/Kyiv')::date end between v_from and v_to and user_id in (select user_id from act))),
    'bt', (select jsonb_build_object('n', count(*), 'acc', count(*) filter (where b_paid), 'fin', count(*) filter (where b_paid and a_kg is not null and b_kg is not null),
                                     'gone', count(*) filter (where state = 'gone' and not coalesce(b_paid, false)))
             from public.battles where (created_at at time zone 'Europe/Kyiv')::date between v_from and v_to and a not in (select user_id from bot)),
    'push', (select coalesce(jsonb_agg(x order by x.n desc), '[]') from (
              select p.kind k, count(*) n, count(distinct p.user_id) u,
                     count(*) filter (where exists (select 1 from pd where pd.user_id = p.user_id
                        and pd.day = (p.at at time zone 'Europe/Kyiv')::date + 1)) back
                from public.push_log p where (p.at at time zone 'Europe/Kyiv')::date between v_from and v_to and p.user_id not in (select user_id from bot)
               group by 1) x),
    'gap', (select coalesce(jsonb_agg(x order by x.n desc), '[]') from (
              select lake, count(*) n, count(distinct user_id) u, round((percentile_cont(0.5) within group (order by g) / 60000.0)::numeric, 1) as min
                from (select user_id, lake, t - lag(t) over (partition by user_id, lake, day order by t) as g
                        from fish where day between v_from and v_to and t is not null and lake is not null) z
               where g is null or g between 0 and 1800000 group by lake) x),
    'empty', (select jsonb_build_object('days', count(*) filter (where water_s >= 600),
                'empty', count(*) filter (where water_s >= 600 and not exists (select 1 from fish f where f.user_id = pd.user_id and f.day = pd.day)),
                'u', count(distinct user_id) filter (where water_s >= 600 and not exists (select 1 from fish f where f.user_id = pd.user_id and f.day = pd.day)))
                from pd where day between v_from and v_to),
    'err', jsonb_build_object(
      'ses', (select coalesce(sum(ses), 0) from pd where day between v_from and v_to),
      'n', (select coalesce(sum(n), 0) from public.client_errors where day between v_from and v_to and user_id not in (select user_id from bot)),
      'ver', (select coalesce(jsonb_agg(x order by x.v desc), '[]') from (
                select c.ver v, sum(c.n) n, count(distinct c.user_id) u,
                       (select count(*) from public.wallets w where w.game_version = c.ver and w.user_id not in (select user_id from bot)) on_ver
                  from public.client_errors c where c.day between v_from and v_to and c.user_id not in (select user_id from bot)
                 group by c.ver order by c.ver desc limit 8) x))
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_ux(date, date) from public, anon;
grant execute on function public.sf_admin_ux(date, date) to authenticated;

-- 12.12: one player's card on «Гравці» (the side panel; Андрій 12.12, variant B — by tabs). Reads only. The list row already
-- has who / device / level / Луска; this adds: profile and privacy, progress from the cloud save (streak, lakes, species
-- seen), fish (count, kg, trophies, released, sold, the biggest, favourite lake / lure, species, lake records, weekly
-- league), friends / blocks / invites, battles, contests, day awards, Луска by kind, purchases, the shop steps, pushes,
-- errors. The phone's own settings (sound, live water, 3D rod, hand) are not on the server.
create or replace function public.sf_admin_player(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_wk date := date_trunc('week', (now() at time zone 'Europe/Kyiv')::date)::date;
  r jsonb;
begin
  perform public.sf_admin_check();
  if p_id is null or not exists (select 1 from auth.users where id = p_id) then return null; end if;
  with
    rl as (select c.rules->'fish' f from public.server_config c where c.id = 1),
    led as materialized (select l.k, l.sum, l.op, l.created_at from public.wallet_ledger l where l.user_id = p_id and l.ok),
    fish as (select op->>'sp' sp, op->>'lake' lake, split_part(op->>'lure', '|', 1) lure, nullif(split_part(op->>'lure', '|', 2), '') size,
                    coalesce((op->>'kg')::numeric, 0) kg, created_at,
                    coalesce((op->>'kg')::numeric, 0) >= coalesce(((select f from rl)->(op->>'sp')->>'tk')::numeric, 1e9) tr
               from led where k = 'fish'),
    sv as (select s.data->'prog' p from public.saves s where s.user_id = p_id order by s.updated_at desc nulls last limit 1),
    bt as (select b.*, (b.a = p_id) me_a from public.battles b where (b.a = p_id or b.b = p_id))
  select jsonb_build_object(
    'id', p_id,
    'prof', (select jsonb_build_object('nick', pr.nick, 'tag', pr.tag, 'ava', pr.ava, 'lang', pr.lang, 'cc', pr.cc,
               'hidden', pr.hidden, 'board_off', pr.board_off, 'online_off', pr.online_off, 'pub', pr.pub,
               'water_at', pr.water_at, 'water_lake', pr.water_lake, 'nick_at', pr.nick_at, 'created', pr.created_at)
               from public.profiles pr where pr.user_id = p_id),
    'acct', (select jsonb_build_object('created', u.created_at, 'signin', u.last_sign_in_at, 'anon', u.is_anonymous,
               'prov', (select coalesce(jsonb_agg(jsonb_build_object('p', i.provider, 'at', i.created_at) order by i.created_at), '[]') from auth.identities i where i.user_id = p_id))
               from auth.users u where u.id = p_id),
    'wal', (select jsonb_build_object('bal', w.bal, 'earned', w.earned, 'rew', w.rew, 'spent', w.spent, 'iap', w.iap, 'lvl', w.lvl,
               'xp', w.xp, 'karma', w.karma, 'sus', w.sus is not null, 'ver', w.game_version, 'upd', w.updated_at)
               from public.wallets w where w.user_id = p_id),
    'prog', (select jsonb_build_object('streak', p->'streak',
               'lakes', (select count(*) from jsonb_array_elements_text(case when jsonb_typeof(p->'lakes') = 'array' then p->'lakes' else '[]' end)),
               'forever', (select count(*) from jsonb_object_keys(case when jsonb_typeof(p->'all') = 'object' then p->'all' else '{}' end)),
               'seen_lakes', (select count(*) from jsonb_object_keys(case when jsonb_typeof(p->'seen') = 'object' then p->'seen' else '{}' end)),
               'seen_sp', (select count(distinct k2) from jsonb_each(case when jsonb_typeof(p->'seen') = 'object' then p->'seen' else '{}' end) e,
                             jsonb_object_keys(case when jsonb_typeof(e.value) = 'object' then e.value else '{}' end) k2),
               'lures_got', (select count(*) from jsonb_object_keys(case when jsonb_typeof(p->'got') = 'object' then p->'got' else '{}' end)),
               'first_done', coalesce((p->'first'->>'all')::boolean, false))
               from sv),
    'play', (select jsonb_build_object('days', count(*) filter (where play_s > 0), 'play_s', sum(play_s), 'water_s', sum(water_s), 'ses', sum(ses),
               'first', min(day) filter (where play_s > 0), 'last', max(day) filter (where play_s > 0),
               'd7', count(*) filter (where play_s > 0 and day > v_today - 7), 'd30', count(*) filter (where play_s > 0 and day > v_today - 30),
               'plat', (select jsonb_object_agg(coalesce(plat, '?'), n) from (select plat, count(*) n from public.play_days where user_id = p_id and play_s > 0 group by 1) x))
               from public.play_days where user_id = p_id),
    'fish', (select jsonb_build_object('n', count(*), 'kg', round(coalesce(sum(kg), 0), 1), 'tr', count(*) filter (where tr),
               'sp', count(distinct sp), 'lakes', count(distinct lake),
               'rel', (select count(*) from led where k = 'rel'), 'sold', (select count(*) from led where k = 'sell'),
               'sold_su', (select coalesce(sum(sum), 0) from led where k = 'sell'),
               'big', (select jsonb_build_object('sp', sp, 'kg', kg, 'lake', lake, 'lure', lure, 'size', size, 'at', created_at) from fish order by kg desc, created_at limit 1),
               'lake', (select jsonb_build_object('k', lake, 'n', count(*)) from fish group by lake order by count(*) desc limit 1),
               'lure', (select jsonb_build_object('k', lure, 'n', count(*)) from fish where lure <> '' group by lure order by count(*) desc limit 1),
               'd7', count(*) filter (where created_at > now() - interval '7 days'))
               from fish),
    'tops', (select coalesce(jsonb_agg(x order by x.kg desc), '[]') from (select sp, max(kg) kg from fish group by sp order by 2 desc limit 6) x),
    'recs', (select coalesce(jsonb_agg(jsonb_build_object('lake', bl.lake, 'sp', bl.sp, 'kg', bl.kg) order by bl.kg desc), '[]')
               from public.board_lake bl where bl.user_id = p_id
                and bl.kg >= (select max(b2.kg) from public.board_lake b2 where b2.lake = bl.lake and b2.sp = bl.sp)),
    'week', (select jsonb_build_object('kg', bw.kg, 'place', (select count(*) + 1 from public.board_week b2 where b2.wk = bw.wk and b2.kg > bw.kg),
               'of', (select count(*) from public.board_week b2 where b2.wk = bw.wk)) from public.board_week bw where bw.user_id = p_id and bw.wk = v_wk),
    'league', (select coalesce(jsonb_agg(jsonb_build_object('week', week, 'lg', lg, 'place', place, 'prize', prize) order by week desc), '[]') from public.league_wins where user_id = p_id),
    'soc', jsonb_build_object(
      'friends', (select count(*) from public.friends where a = p_id or b = p_id),
      'req_in', (select count(*) from public.friend_req where target = p_id and state = 'wait'),
      'blocked', (select count(*) from public.blocks where blocker = p_id),
      'blocked_by', (select count(*) from public.blocks where blocked = p_id),
      'invited', (select count(*) from public.invites where inviter = p_id),
      'invited_by', exists (select 1 from public.invites where invitee = p_id)),
    'bt', (select jsonb_build_object('n', count(*) filter (where b_paid), 'sent', count(*) filter (where me_a),
               'win', count(*) filter (where b_paid and a_kg is not null and b_kg is not null and (case when me_a then a_kg > b_kg else b_kg > a_kg end)),
               'loss', count(*) filter (where b_paid and a_kg is not null and b_kg is not null and (case when me_a then a_kg < b_kg else b_kg < a_kg end)),
               'gone', count(*) filter (where state = 'gone' and not coalesce(b_paid, false)),
               'stake', coalesce(sum(case when b_paid then stake end), 0),
               'won_su', (select coalesce(sum(sum), 0) from led where k = 'battle'), 'last', max(created_at))
               from bt),
    'fest', (select jsonb_build_object('n', count(*), 'best', min(place), 'top3', count(*) filter (where place <= 3), 'prize', coalesce(sum(prize), 0),
               'last', (select coalesce(jsonb_agg(x order by x.day desc), '[]') from (select day, place, pts, prize, cc,
                          (select count(*) from public.fest_entries f2 where f2.day = f.day and coalesce(f2.cc, '') = coalesce(f.cc, '')) of
                          from public.fest_entries f where f.user_id = p_id order by day desc limit 5) x))
               from public.fest_entries where user_id = p_id),
    'awards', (select coalesce(jsonb_agg(jsonb_build_object('day', day, 'kind', kind, 'prize', prize) order by day desc), '[]') from (select * from public.day_awards where user_id = p_id order by day desc limit 8) a),
    'luska', (select coalesce(jsonb_agg(x order by abs(x.su) desc), '[]') from (select k, count(*) n, sum(sum) su from led where k <> 'fish' group by k) x),
    'iap', (select jsonb_build_object('n', count(*) filter (where not test), 'test', count(*) filter (where test),
               'uah', round(coalesce(sum(total * rate_uah) filter (where not test and state = 'ok' and voided_at is null), 0)::numeric, 2),
               'back', count(*) filter (where voided_at is not null or ostate = 'REFUNDED'), 'last', max(paid_at))
               from public.iap_receipts where user_id = p_id),
    'shop', (select jsonb_object_agg(step, n) from (select step, sum(n) n from public.shop_events where user_id = p_id group by step) x),
    'push', jsonb_build_object(
      'tokens', (select coalesce(jsonb_agg(distinct platform), '[]') from public.push_tokens where user_id = p_id),
      'prefs', (select to_jsonb(pp) - 'user_id' from public.push_prefs pp where pp.user_id = p_id),
      'sent30', (select count(*) from public.push_log where user_id = p_id and at > now() - interval '30 days')),
    'err', (select jsonb_build_object('n', coalesce(sum(n), 0), 'last', max(last_at)) from public.client_errors where user_id = p_id and day > v_today - 30),
    'bot', p_id in (select b.user_id from public.sf_admin_bots() b)
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_player(uuid) from public, anon;
grant execute on function public.sf_admin_player(uuid) to authenticated;

-- 30.12: «Унікальні речі» (з 29.12, гра 2.85): що й скільки купують за Луску — Медальйон удачі і Щаслива кепка (k = 'luck', op.item),
-- «Підняти кльов» (k = 'up', op.lake), 4 рамки аватарки і снасті SF Edition (k = 'tackle', op.item), ремонт SF Edition (k = 'fix' / 'rodfix',
-- op.item — речі Edition). Лише журнал Луски, без роботів; період — як у sf_admin_range (київські дні, до 400). Тільки читає.
create or replace function public.sf_admin_uniq(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Europe/Kyiv')::date;
  v_from date; v_to date; v_n integer; v_g text;
  v_t0 timestamptz; v_t1 timestamptz; v_p0 timestamptz;
  r jsonb;
begin
  perform public.sf_admin_check();
  v_to   := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_to);
  if v_to - v_from > 400 then v_from := v_to - 400; end if;
  v_n  := v_to - v_from + 1;
  v_g  := case when v_n = 1 then 'hour' when v_n <= 92 then 'day' else 'week' end;
  v_t0 := v_from::timestamp at time zone 'Europe/Kyiv';
  v_t1 := (v_to + 1)::timestamp at time zone 'Europe/Kyiv';
  v_p0 := (v_from - v_n)::timestamp at time zone 'Europe/Kyiv';

  with
    b as (
      select to_char(x, 'YYYY-MM-DD"T"HH24') k from generate_series(v_from::timestamp, v_from::timestamp + interval '23 hours', interval '1 hour') x where v_g = 'hour'
      union all
      select to_char(x, 'YYYY-MM-DD') from generate_series(v_from::timestamp, v_to::timestamp, interval '1 day') x where v_g = 'day'
      union all
      select to_char(x, 'YYYY-MM-DD') from generate_series(date_trunc('week', v_from::timestamp), v_to::timestamp, interval '1 week') x where v_g = 'week'),
    l as (select user_id, created_at, -sum s, op->>'lake' lake,
                 case when k = 'luck' then op->>'item' when k = 'up' then 'up' when k in ('fix', 'rodfix') then 'edfix' else op->>'item' end it,
                 case v_g when 'hour' then to_char(created_at at time zone 'Europe/Kyiv', 'YYYY-MM-DD"T"HH24')
                          when 'day'  then to_char(created_at at time zone 'Europe/Kyiv', 'YYYY-MM-DD')
                          else to_char(date_trunc('week', created_at at time zone 'Europe/Kyiv'), 'YYYY-MM-DD') end bk
            from public.wallet_ledger
           where ok and sum < 0 and created_at >= v_p0 and created_at < v_t1
             and (k in ('luck', 'up')
                  or (k = 'tackle' and op->>'item' in ('frames', 'edspin', 'er4000', 'epe12', 'edcast', 'em200', 'epe20'))
                  or (k in ('fix', 'rodfix') and op->>'item' in ('edspin', 'er4000', 'epe12', 'edcast', 'em200', 'epe20')))
             and user_id not in (select x.user_id from public.sf_admin_bots() x)),
    lc as (select * from l where created_at >= v_t0),
    who as (select user_id, coalesce(nullif(nick, ''), '?') || '#' || lpad(coalesce(tag, 0)::text, 4, '0') nick from public.profiles)
  select jsonb_build_object(
    'at', now(), 'from', v_from, 'to', v_to, 'days', v_n, 'g', v_g, 'today', v_today,
    'items', (select coalesce(jsonb_agg(x order by x.s desc), '[]'::jsonb) from (
                select it, count(*) n, count(distinct user_id) p, sum(s) s,
                       (select count(*) from (select 1 from lc c2 where c2.it = lc.it group by c2.user_id having count(*) > 1) q) rep
                  from lc group by it) x),
    'prev', (select coalesce(jsonb_object_agg(it, jsonb_build_object('n', n, 's', s)), '{}'::jsonb) from (
                select it, count(*) n, sum(s) s from l where created_at < v_t0 group by it) x),
    'series', (select coalesce(jsonb_agg(jsonb_build_object('k', b.k, 's', coalesce(e.s, 0), 'n', coalesce(e.n, 0), 'p', coalesce(e.p, 0)) order by b.k), '[]'::jsonb)
                 from b left join (select bk, sum(s) s, count(*) n, count(distinct user_id) p from lc group by bk) e on e.bk = b.k),
    'lakes', (select coalesce(jsonb_agg(x order by x.n desc), '[]'::jsonb) from (
                select lake, count(*) n, count(distinct user_id) p, sum(s) s, max(created_at) last from lc where it = 'up' group by lake) x),
    'buyers', (select coalesce(jsonb_agg(x order by x.s desc, x.last desc), '[]'::jsonb) from (
                select a.user_id u, w.nick, a.n, a.s, a.last, (select jsonb_object_agg(i.it, i.c) from (select c.it, count(*) c from lc c where c.user_id = a.user_id group by c.it) i) its
                  from (select user_id, count(*) n, sum(s) s, max(created_at) last from lc group by user_id) a left join who w using (user_id)) x),
    'now', jsonb_build_object(
       'medal', (select count(distinct user_id) from l where it = 'medal' and created_at > now() - interval '24 hours'),
       'cap', (select count(distinct user_id) from l where it = 'cap' and created_at > now() - interval '24 hours'),
       'up', (select coalesce(jsonb_agg(distinct lake), '[]'::jsonb) from l where it = 'up' and created_at > now() - interval '15 minutes')),
    -- усе, що пішло з гри за період (як «Пішло з гри» в Економіці: без ставок і внесків, з комісією батлів і часткою змагань), — для частки
    'out', (select coalesce(-sum(sum) filter (where sum < 0 and k not in ('stake', 'battle', 'bback', 'fjoin', 'fest', 'iapback')), 0)
                   + greatest(0, -coalesce(sum(sum) filter (where k in ('stake', 'battle', 'bback')), 0))
                   + greatest(0, -coalesce(sum(sum) filter (where k in ('fjoin', 'fest')), 0))
              from public.wallet_ledger where ok and created_at >= v_t0 and created_at < v_t1
               and user_id not in (select x.user_id from public.sf_admin_bots() x))
  ) into r;
  return r;
end $$;
revoke all on function public.sf_admin_uniq(date, date) from public, anon;
grant execute on function public.sf_admin_uniq(date, date) to authenticated;
