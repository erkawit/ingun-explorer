-- Community board at /board. Visitors reach it only through the public.board_* functions below:
-- the tables sit in a schema the API does not expose, with row level security on and no grants.
-- No IP address is stored. Rate limits use a keyed hash whose key is replaced every day.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema board;
revoke all on schema board from public;

create table board.posts (
  id bigint generated always as identity primary key,
  parent_id bigint references board.posts on delete cascade,
  kind text not null check (kind in ('idea', 'bug', 'ask', 'talk')),
  name text not null check (char_length(name) <= 40),
  body text not null check (char_length(body) <= 2000),
  author bytea,                 -- sha256 of a random code kept in the visitor's browser
  team boolean not null default false,
  status text not null default 'ok' check (status in ('ok', 'held', 'gone')),
  checked boolean not null default false,  -- a moderator approved it, so reports no longer hide it
  hearts int not null default 0,
  likes int not null default 0,
  created_at timestamptz not null default now()
);
create index on board.posts (created_at desc) where parent_id is null;
create index on board.posts (parent_id, id);
create index on board.posts (status) where status = 'held';

create table board.reactions (
  post_id bigint not null references board.posts on delete cascade,
  who bytea not null,
  kind text not null check (kind in ('heart', 'like')),
  primary key (post_id, who, kind)
);
create table board.reports (
  post_id bigint not null references board.posts on delete cascade,
  net bytea not null,
  who bytea not null,
  at timestamptz not null default now(),
  primary key (post_id, net),
  unique (post_id, who)
);
create table board.hits (net bytea not null, act text not null, at timestamptz not null default now());
create index on board.hits (net, act, at);
create index on board.hits (at);
create table board.settings (
  one boolean primary key default true check (one),
  salt bytea not null default extensions.gen_random_bytes(32),
  salt_day date not null default current_date,
  admin_hash text,              -- bcrypt; null means nobody can moderate
  is_open boolean not null default true,
  hold_new boolean not null default false
);
insert into board.settings default values;

alter table board.posts enable row level security;
alter table board.reactions enable row level security;
alter table board.reports enable row level security;
alter table board.hits enable row level security;
alter table board.settings enable row level security;

create function board.who(p_token text) returns bytea language sql immutable set search_path = '' as $$
  select case when p_token ~ '^[0-9a-f]{32}$' then extensions.digest(p_token, 'sha256') end
$$;

-- Cloudflare, in front of Supabase, sets cf-connecting-ip itself, so a visitor can't forge it.
-- IPv6 visitors usually hold a whole /64, so that counts as one network.
create function board.net() returns bytea language plpgsql volatile set search_path = '' as $$
declare
  ip text := coalesce(nullif(current_setting('request.headers', true), '')::json ->> 'cf-connecting-ip', 'unknown');
  s bytea;
begin
  update board.settings set salt = extensions.gen_random_bytes(32), salt_day = current_date where salt_day <> current_date;
  select salt into s from board.settings;
  if ip like '%:%' then ip := host(network(set_masklen(ip::inet, 64))); end if;
  return extensions.hmac(convert_to(ip, 'UTF8'), s, 'sha256');
end $$;

-- True when this network may do it once more. The attempt is counted.
create function board.allow(p_net bytea, p_act text, p_max int, p_window interval) returns boolean language plpgsql volatile set search_path = '' as $$
declare n int;
begin
  perform pg_advisory_xact_lock(hashtextextended(encode(p_net, 'hex') || p_act, 0));
  delete from board.hits where at < now() - interval '1 day';
  select count(*) into n from board.hits where net = p_net and act = p_act and at > now() - p_window;
  if n >= p_max then return false; end if;
  insert into board.hits (net, act) values (p_net, p_act);
  return true;
end $$;

-- Drops control and text-direction characters, and piles of marks that spill over other posts.
create function board.clean(p text) returns text language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(regexp_replace(regexp_replace(regexp_replace(replace(coalesce(p, ''), chr(13), ''),
    '[\u0001-\u0009\u000b-\u001f\u007f-\u009f\u200b\u200e\u200f\u202a-\u202e\u2060-\u2069\ufeff]', ' ', 'g'),
    '([\u0300-\u036f\u0e31\u0e34-\u0e3a\u0e47-\u0e4e]{3})[\u0300-\u036f\u0e31\u0e34-\u0e3a\u0e47-\u0e4e]+', '\1', 'g'),
    '[ \u00a0]+\n', E'\n', 'g'), '\n{3,}', E'\n\n', 'g'), E' \n')
$$;

create function board.is_admin(p_key text) returns boolean language plpgsql volatile set search_path = '' as $$
declare h text; n bytea := board.net(); tries int;
begin
  select admin_hash into h from board.settings;
  if h is null or p_key is null or octet_length(p_key) not between 12 and 72 then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended(encode(n, 'hex') || 'key', 0));
  select count(*) into tries from board.hits where net = n and act = 'key' and at > now() - interval '1 hour';
  if tries >= 10 then return false; end if;
  if extensions.crypt(p_key, h) = h then return true; end if;
  insert into board.hits (net, act) values (n, 'key');
  return false;
end $$;

create function board.view(p board.posts, p_who bytea) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'kind', p.kind, 'name', p.name, 'body', p.body, 'team', p.team, 'status', p.status,
    'at', p.created_at, 'hearts', p.hearts, 'likes', p.likes, 'mine', coalesce(p.author = p_who, false),
    'hearted', exists (select 1 from board.reactions r where r.post_id = p.id and r.who = p_who and r.kind = 'heart'),
    'liked', exists (select 1 from board.reactions r where r.post_id = p.id and r.who = p_who and r.kind = 'like'))
$$;

create function public.board_list(p_token text default null, p_kind text default null, p_sort text default 'new', p_skip int default 0)
returns jsonb language sql stable security definer set search_path = '' as $$
  with me as (select board.who(p_token) as who),
  page as (
    select p.*, row_number() over () as pos from (
      select p.* from board.posts p, me
      where p.parent_id is null and (p.status in ('ok', 'gone') or p.author = me.who) and (p_kind is null or p.kind = p_kind)
      order by case when p_sort = 'top' then p.hearts + p.likes end desc nulls last, p.id desc
      limit 21 offset least(greatest(coalesce(p_skip, 0), 0), 5000)
    ) p
  )
  select jsonb_build_object(
    'open', (select is_open from board.settings),
    'more', (select count(*) > 20 from page),
    'posts', coalesce((select jsonb_agg(board.view(b, me.who) || jsonb_build_object('replies', coalesce(
      (select jsonb_agg(board.view(r, me.who) order by r.id) from board.posts r
       where r.parent_id = b.id and (r.status = 'ok' or r.author = me.who)), '[]'::jsonb)) order by page.pos)
      from page join board.posts b on b.id = page.id, me where page.pos <= 20), '[]'::jsonb))
$$;

-- Failures come back as {"error": code} instead of being raised: raising would also undo the rate-limit count.
create function public.board_post(p_token text, p_body text, p_name text default '', p_kind text default 'talk', p_parent bigint default null, p_trap text default '', p_key text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  me bytea := board.who(p_token); n bytea; b text; nm text; st text := 'ok'; boss boolean := false; top board.posts; conf board.settings; made board.posts;
begin
  if me is null or coalesce(p_trap, '') <> '' then return '{"error":"bad"}'; end if;
  if octet_length(p_body) > 20000 or octet_length(p_name) > 1000 then return '{"error":"long"}'; end if;
  b := board.clean(p_body); nm := regexp_replace(board.clean(p_name), '\s+', ' ', 'g');
  if char_length(b) < 3 then return '{"error":"short"}'; end if;
  if char_length(b) > 2000 or char_length(nm) > 40 then return '{"error":"long"}'; end if;
  if p_key is not null then
    boss := board.is_admin(p_key);
    if not boss then return '{"error":"key"}'; end if;
  end if;
  select * into conf from board.settings;
  if not boss then
    if not conf.is_open then return '{"error":"closed"}'; end if;
    if regexp_replace(lower(nm), '[^a-z0-9\u0e00-\u0e7f]', '', 'g') ~ '(ingun|playch|admin|moderator|แอดมิน|ทีมงาน|ผู้ดูแล)' then return '{"error":"name"}'; end if;
    if (b || ' ' || nm) ~* '(https?:|www\.|[a-z0-9-]\.(com|net|org|xyz|top|ru|cn|info|link|shop|online|site|ly|cc|bet|vip|club|live|win|me|gg)(/|\M))' then return '{"error":"link"}'; end if;
    if (b || ' ' || nm) ~* '(สล็อต|บาคาร่า|คาสิโน|พนัน|แทงบอล|หวยออนไลน์|เครดิตฟรี|เงินกู้|casino|viagra|porn)' or conf.hold_new then st := 'held'; end if;
  end if;
  if p_parent is not null then
    select * into top from board.posts where id = p_parent and parent_id is null and status = 'ok' for update;
    if not found then return '{"error":"missing"}'; end if;
    if (select count(*) from board.posts where parent_id = p_parent) >= 100 then return '{"error":"full"}'; end if;
    p_kind := top.kind;
  elsif p_kind is null or p_kind not in ('idea', 'bug', 'ask', 'talk') then return '{"error":"bad"}';
  end if;
  if not boss then
    n := board.net();
    if not board.allow(n, 'post', 8, interval '10 minutes') or not board.allow(n, 'post-day', 60, interval '1 day') then return '{"error":"slow"}'; end if;
    perform pg_advisory_xact_lock(hashtextextended('board-post', 0));
    if (select count(*) from board.posts where created_at > now() - interval '1 day') >= 500 then return '{"error":"busy"}'; end if;
    if exists (select 1 from board.posts where body = b and created_at > now() - interval '1 day') then return '{"error":"twice"}'; end if;
  end if;
  insert into board.posts (parent_id, kind, name, body, author, team, status, checked)
    values (p_parent, p_kind, case when boss then 'IngUn' else nm end, b, me, boss, st, boss) returning * into made;
  return jsonb_build_object('post', board.view(made, me) || '{"replies":[]}');
end $$;

create function public.board_react(p_token text, p_id bigint, p_kind text, p_on boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me bytea := board.who(p_token); p board.posts;
begin
  if me is null or p_on is null or p_kind is null or p_kind not in ('heart', 'like') then return '{"error":"bad"}'; end if;
  if not board.allow(board.net(), 'react', 60, interval '10 minutes') then return '{"error":"slow"}'; end if;
  perform 1 from board.posts where id = p_id and status = 'ok' for update;
  if not found then return '{"error":"missing"}'; end if;
  if p_on then insert into board.reactions values (p_id, me, p_kind) on conflict do nothing;
  else delete from board.reactions where post_id = p_id and who = me and kind = p_kind; end if;
  update board.posts set
    hearts = (select count(*) from board.reactions where post_id = p_id and kind = 'heart'),
    likes = (select count(*) from board.reactions where post_id = p_id and kind = 'like')
    where id = p_id returning * into p;
  return jsonb_build_object('hearts', p.hearts, 'likes', p.likes);
end $$;

-- Three reports from different networks hide a post until a moderator looks at it.
create function public.board_report(p_token text, p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me bytea := board.who(p_token); n bytea := board.net();
begin
  if me is null then return '{"error":"bad"}'; end if;
  if not board.allow(n, 'report', 10, interval '1 day') then return '{"error":"slow"}'; end if;
  perform 1 from board.posts where id = p_id and status = 'ok' and not team for update;
  if not found then return '{"error":"missing"}'; end if;
  insert into board.reports (post_id, net, who) values (p_id, n, me) on conflict do nothing;
  update board.posts set status = 'held' where id = p_id and not checked and (select count(*) from board.reports where post_id = p_id) >= 3;
  return '{"ok":true}';
end $$;

-- Removes the visitor's own post for good. If others have replied, an empty "removed" line keeps their replies in place.
create function public.board_delete(p_token text, p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me bytea := board.who(p_token);
begin
  perform 1 from board.posts where id = p_id and author = me for update;
  if not found then return '{"error":"missing"}'; end if;
  if exists (select 1 from board.posts where parent_id = p_id) then
    delete from board.reactions where post_id = p_id;
    delete from board.reports where post_id = p_id;
    update board.posts set status = 'gone', name = '', body = '', author = null, team = false, hearts = 0, likes = 0 where id = p_id;
  else delete from board.posts where id = p_id; end if;
  return '{"ok":true}';
end $$;

create function public.board_admin(p_key text, p_do text default 'list', p_id bigint default null, p_new text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  if not board.is_admin(p_key) then return '{"error":"key"}'; end if;
  case p_do
    when 'list' then null;
    when 'remove' then delete from board.posts where id = p_id;
    when 'approve' then
      delete from board.reports where post_id = p_id;
      update board.posts set status = 'ok', checked = true where id = p_id and status <> 'gone';
    when 'open' then update board.settings set is_open = true;
    when 'close' then update board.settings set is_open = false;
    when 'hold' then update board.settings set hold_new = true;
    when 'unhold' then update board.settings set hold_new = false;
    when 'rekey' then
      if p_new is null or octet_length(p_new) not between 12 and 72 then return '{"error":"weak"}'; end if;
      update board.settings set admin_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10));
    else return '{"error":"bad"}';
  end case;
  return (select jsonb_build_object('open', s.is_open, 'hold', s.hold_new, 'queue', coalesce((
    select jsonb_agg(board.view(p, null) || jsonb_build_object('reports', q.n) order by p.id desc)
    from (select x.id, (select count(*) from board.reports r where r.post_id = x.id) as n from board.posts x) q join board.posts p on p.id = q.id
    where p.status = 'held' or q.n > 0), '[]'::jsonb)) from board.settings s);
end $$;

revoke execute on all functions in schema board from public;
revoke execute on function public.board_list, public.board_post, public.board_react, public.board_report, public.board_delete, public.board_admin from public;
grant execute on function public.board_list, public.board_post, public.board_react, public.board_report, public.board_delete, public.board_admin to anon;
