-- Sari Zambak - Supabase kurulumu. Supabase > SQL Editor'e yapistirip RUN et.
-- Tablolara dogrudan erisim kapali (RLS, policy yok). Uygulama sadece asagidaki fonksiyonlari cagirir.

create table if not exists zm_users (
  id serial primary key, email text unique not null, created bigint not null, seed bigint not null,
  tz int not null default 0, plant_day int not null, restarts int not null default 0, last_seen bigint not null);
create table if not exists zm_waters (
  user_id int not null references zm_users(id) on delete cascade, day int not null, ts bigint not null, by_who text,
  primary key (user_id, day));
create table if not exists zm_bonuses (
  id serial primary key, user_id int not null references zm_users(id) on delete cascade, ts bigint not null, n int not null);
create table if not exists zm_events (
  id bigserial primary key, ts bigint not null, email text not null, type text not null, by_who text, n int, day int, extra bigint);
create index if not exists zm_events_ts on zm_events(ts desc);
create table if not exists zm_settings (k text primary key, v text not null);

alter table zm_users enable row level security;
alter table zm_waters enable row level security;
alter table zm_bonuses enable row level security;
alter table zm_events enable row level security;
alter table zm_settings enable row level security;

-- >>> ADMIN ANAHTARI: asagidaki 'DEGISTIR-BENI' yerine kendi gizli sifreni yaz <<<
insert into zm_settings(k, v) values ('admin_key', 'DEGISTIR-BENI'), ('shift_ms', '0'), ('max_lives', '3')
on conflict (k) do nothing;

-- ---------- yardimcilar ----------
create or replace function zm_now() returns bigint language sql security definer set search_path = public as $$
  select (extract(epoch from clock_timestamp()) * 1000)::bigint + (select s.v::bigint from zm_settings s where s.k = 'shift_ms') $$;

create or replace function zm_day(ms bigint, tz int) returns int language sql immutable as $$
  select floor((ms - tz * 60000) / 86400000.0)::int $$;

create or replace function zm_max() returns int language sql security definer set search_path = public as $$
  select s.v::int from zm_settings s where s.k = 'max_lives' $$;

create or replace function zm_event(p_email text, p_type text, p_by text default null, p_n int default null, p_day int default null, p_extra bigint default null)
returns void language sql security definer set search_path = public as $$
  insert into zm_events(ts, email, type, by_who, n, day, extra) values (zm_now(), p_email, p_type, p_by, p_n, p_day, p_extra) $$;

create or replace function zm_compute(u zm_users) returns jsonb language plpgsql security definer set search_path = public as $$
declare t bigint := zm_now(); today int; missed int[]; bonus int; lives int; wts bigint; lastw bigint; wcount int;
begin
  today := zm_day(t, u.tz);
  select coalesce(array_agg(d order by d), '{}') into missed
    from generate_series(u.plant_day, today - 1) d
    where not exists (select 1 from zm_waters w where w.user_id = u.id and w.day = d);
  select coalesce(sum(n), 0) into bonus from zm_bonuses where user_id = u.id and ts <= t;
  lives := zm_max() + bonus - coalesce(array_length(missed, 1), 0);
  select ts into wts from zm_waters where user_id = u.id and day = today;
  select ts into lastw from zm_waters where user_id = u.id order by day desc limit 1;
  select count(*) into wcount from zm_waters where user_id = u.id;
  return jsonb_build_object('email', u.email, 'seed', u.seed, 'max', zm_max(), 'lives', greatest(0, lives), 'rawLives', lives,
    'dead', lives <= 0, 'wToday', wts is not null, 'wateredAt', wts, 'lastWater', lastw, 'today', today,
    'dayNo', today - u.plant_day + 1, 'serverNow', t, 'tz', u.tz, 'missed', to_jsonb(missed), 'created', u.created,
    'lastSeen', u.last_seen, 'restarts', u.restarts, 'totalWaters', wcount);
end $$;

-- ---------- uygulama fonksiyonlari ----------
create or replace function zm_login(p_email text, p_tz int default 0) returns jsonb language plpgsql security definer set search_path = public as $$
declare e text := lower(trim(p_email)); u zm_users; t bigint := zm_now(); tz int := greatest(-840, least(840, coalesce(p_tz, 0)));
begin
  if e is null or e !~ '^[^@\s]+@[^@\s]+\.[^@\s]{2,}$' or length(e) > 190 then return jsonb_build_object('error', 'bad_email'); end if;
  select * into u from zm_users where email = e;
  if not found then
    insert into zm_users(email, created, seed, tz, plant_day, last_seen) values (e, t, (random() * 999999998 + 1)::bigint, tz, zm_day(t, tz), t) returning * into u;
    perform zm_event(e, 'signup');
  else
    update zm_users set last_seen = t where id = u.id returning * into u;
  end if;
  perform zm_event(e, 'login');
  return zm_compute(u);
end $$;

create or replace function zm_state(p_email text) returns jsonb language plpgsql security definer set search_path = public as $$
declare u zm_users;
begin
  select * into u from zm_users where email = lower(trim(p_email));
  if not found then return jsonb_build_object('error', 'no_user'); end if;
  update zm_users set last_seen = zm_now() where id = u.id returning * into u;
  return zm_compute(u);
end $$;

create or replace function zm_do_water(u zm_users, p_by text) returns jsonb language plpgsql security definer set search_path = public as $$
declare c jsonb := zm_compute(u);
begin
  if (c->>'dead')::boolean then return jsonb_build_object('error', 'dead', 'state', c); end if;
  if (c->>'wToday')::boolean then return jsonb_build_object('error', 'already', 'state', c); end if;
  insert into zm_waters(user_id, day, ts, by_who) values (u.id, (c->>'today')::int, zm_now(), p_by);
  perform zm_event(u.email, 'water', p_by, null, (c->>'today')::int);
  return zm_compute(u);
end $$;

create or replace function zm_do_life(u zm_users, p_by text) returns jsonb language plpgsql security definer set search_path = public as $$
declare c jsonb := zm_compute(u); n int;
begin
  n := case when (c->>'rawLives')::int <= 0 then 1 - (c->>'rawLives')::int else 1 end;
  insert into zm_bonuses(user_id, ts, n) values (u.id, zm_now(), n);
  perform zm_event(u.email, 'life_added', p_by, n);
  return zm_compute(u);
end $$;

create or replace function zm_do_restart(u zm_users, p_by text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  delete from zm_waters where user_id = u.id;
  delete from zm_bonuses where user_id = u.id;
  update zm_users set plant_day = zm_day(zm_now(), tz), seed = (random() * 999999998 + 1)::bigint, restarts = restarts + 1 where id = u.id returning * into u;
  perform zm_event(u.email, 'restart', p_by);
  return zm_compute(u);
end $$;

create or replace function zm_water(p_email text) returns jsonb language plpgsql security definer set search_path = public as $$
declare u zm_users;
begin
  select * into u from zm_users where email = lower(trim(p_email));
  if not found then return jsonb_build_object('error', 'no_user'); end if;
  return zm_do_water(u, 'user');
end $$;

create or replace function zm_restart(p_email text) returns jsonb language plpgsql security definer set search_path = public as $$
declare u zm_users; c jsonb;
begin
  select * into u from zm_users where email = lower(trim(p_email));
  if not found then return jsonb_build_object('error', 'no_user'); end if;
  c := zm_compute(u);
  if not (c->>'dead')::boolean then return jsonb_build_object('error', 'alive', 'state', c); end if;
  return zm_do_restart(u, 'user');
end $$;

-- ---------- admin fonksiyonlari (anahtar ister) ----------
create or replace function zm_auth(p_k text) returns boolean language sql security definer set search_path = public as $$
  select p_k is not null and p_k = (select s.v from zm_settings s where s.k = 'admin_key') and p_k <> 'DEGISTIR-BENI' $$;

create or replace function zm_admin_summary(p_key text) returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not zm_auth(p_key) then return jsonb_build_object('error', 'unauthorized'); end if;
  return jsonb_build_object('now', zm_now(), 'shiftMs', (select s.v::bigint from zm_settings s where s.k = 'shift_ms'), 'maxLives', zm_max(),
    'users', coalesce((select jsonb_agg(zm_compute(u) order by u.last_seen desc) from zm_users u), '[]'::jsonb));
end $$;

create or replace function zm_admin_log(p_key text, p_email text default '', p_limit int default 200) returns jsonb language plpgsql security definer set search_path = public as $$
declare em text := lower(trim(coalesce(p_email, ''))); u zm_users; evs jsonb := '[]'::jsonb; t bigint := zm_now(); today int;
  d int; lives int; died boolean; endts bigint;
begin
  if not zm_auth(p_key) then return jsonb_build_object('error', 'unauthorized'); end if;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into evs from (
    select jsonb_strip_nulls(jsonb_build_object('ts', ts, 'email', email, 'type', type, 'by', by_who, 'n', n, 'day', day,
      'shiftMs', case when type = 'time_shift' then extra end)) x
    from zm_events where em = '' or email = em order by ts desc limit least(1000, greatest(1, p_limit))) s;
  for u in select * from zm_users where em = '' or email = em loop
    today := zm_day(t, u.tz); lives := zm_max(); died := false;
    for d in u.plant_day .. today - 1 loop
      endts := (d + 1)::bigint * 86400000 + u.tz * 60000;
      lives := lives + (select coalesce(sum(n), 0) from zm_bonuses b where b.user_id = u.id and b.ts <= endts and b.ts > endts - 86400000);
      if not exists (select 1 from zm_waters ww where ww.user_id = u.id and ww.day = d) then
        lives := lives - 1;
        evs := evs || jsonb_build_object('ts', endts, 'email', u.email, 'type', 'life_lost', 'day', d, 'lives', greatest(0, lives));
        if lives <= 0 and not died then died := true; evs := evs || jsonb_build_object('ts', endts + 1, 'email', u.email, 'type', 'died', 'day', d); end if;
      end if;
    end loop;
  end loop;
  return jsonb_build_object('now', t, 'events', coalesce((select jsonb_agg(e order by (e->>'ts')::bigint desc) from (select e from jsonb_array_elements(evs) e limit 100000) q), '[]'::jsonb));
end $$;

create or replace function zm_admin_act(p_key text, p_email text, p_action text) returns jsonb language plpgsql security definer set search_path = public as $$
declare u zm_users;
begin
  if not zm_auth(p_key) then return jsonb_build_object('error', 'unauthorized'); end if;
  select * into u from zm_users where email = lower(trim(p_email));
  if not found then return jsonb_build_object('error', 'no_user'); end if;
  if p_action = 'water' then return zm_do_water(u, 'admin');
  elsif p_action = 'life' then return zm_do_life(u, 'admin');
  elsif p_action = 'restart' then return zm_do_restart(u, 'admin');
  end if;
  return jsonb_build_object('error', 'bad_action');
end $$;

create or replace function zm_admin_shift(p_key text, p_hours numeric default 0, p_reset boolean default false) returns jsonb language plpgsql security definer set search_path = public as $$
declare nv bigint;
begin
  if not zm_auth(p_key) then return jsonb_build_object('error', 'unauthorized'); end if;
  nv := case when p_reset then 0 else (select s.v::bigint from zm_settings s where s.k = 'shift_ms') + round(p_hours * 3600000)::bigint end;
  update zm_settings set v = nv::text where k = 'shift_ms';
  perform zm_event('-', 'time_shift', 'admin', null, null, nv);
  return jsonb_build_object('shiftMs', nv, 'now', zm_now());
end $$;

-- ---------- yetkiler: tablolara erisim yok, sadece fonksiyonlar ----------
revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function zm_login(text, int), zm_state(text), zm_water(text), zm_restart(text),
  zm_admin_summary(text), zm_admin_log(text, text, int), zm_admin_act(text, text, text), zm_admin_shift(text, numeric, boolean) to anon, authenticated;

-- zm_admin_delete_user(p_key,p_email): live DB'ye migration ile eklendi (hesap + tum veri silme).
-- zm_get_design() / zm_admin_set_design(p_key,p_design jsonb): tema ayari, zm_settings k='design' (migration ile eklendi)
