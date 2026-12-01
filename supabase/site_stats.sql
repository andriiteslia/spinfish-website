-- spinfish.app home page: the game in numbers (1.12.2026). Only totals of all players together — no nicks, no ids.
-- Read by the website with the publishable key: POST /rest/v1/rpc/sf_site_stats. Not part of the game's db version (db_check).
create or replace function public.sf_site_stats() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'kg',      (select coalesce(round(sum(kg)), 0) from board_tot),                         -- kilograms of fish, all players
    'n',       (select coalesce(sum(n), 0) from board_tot),                                 -- fish landed
    'water_h', (select coalesce(round(sum(water_s) / 3600.0), 0) from play_days),           -- hours on the water
    'water_m', (select coalesce(floor(sum(water_s) / 60.0), 0) from play_days),             -- the same in minutes (the site shows «360 год 30 хв»)
    'battles', (select count(*) from battles where state = 'done'),                         -- battles played to the end
    'big',     (select jsonb_build_object('sp', l.sp, 'kg', l.kg, 'cm', l.cm, 'lake', l.lake)   -- the biggest fish of Ukraine's 10 waters (not of hidden players)
                  from board_lake l left join profiles p on p.user_id = l.user_id
                  where coalesce(p.hidden, false) = false
                    and l.lake in ('prylbychi', 'berezivka', 'dnister', 'dnipro', 'chornyi-omut', 'basivka', 'desna', 'karpaty', 'dunai', 'chorne-more')
                  order by l.kg desc limit 1),
    'at',      now());
$$;
revoke all on function public.sf_site_stats() from public;
grant execute on function public.sf_site_stats() to anon, authenticated;
