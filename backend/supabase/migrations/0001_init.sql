-- ============================================================================
-- Fantex · 0001_init.sql
-- Target: PostgreSQL 15+ (Supabase Postgres, or vanilla Postgres in docker compose)
--
-- Security model
--   * Fastify/Socket.io connects as the database owner (or Supabase service
--     role) and is the only writer for realtime flows. The owner bypasses RLS
--     and enforces authorization in the service layer.
--   * Every public table has RLS enabled. Policies + column-level grants below
--     also make the Supabase Data API safe for the same HS256 JWTs the backend
--     mints (sub = users.id, role = authenticated), as defence in depth.
--   * The `anon` role has no access to any Fantex table or function.
--   * Credential tables (auth_identities, refresh_tokens) have RLS enabled with
--     zero policies: unreachable except by the owner/service role.
--
-- Playback clock contract (shared with backend/src/domain/jam-clock.ts and the
-- iOS JamSyncEngine):
--   position_ms_at(T) = is_playing
--       ? position_ms + (T - started_at_ms)
--       : position_ms
--   T is a server epoch timestamp in milliseconds. `started_at_ms` is the
--   server-clock instant at which `position_ms` was sampled, so every client
--   derives the same position from the same anchor without server round-trips.
-- ============================================================================

begin;

-- ----------------------------------------------------------------------------
-- 0. Platform bootstrap
--    No-ops on Supabase (roles, auth schema and auth.uid() already exist).
--    Creates the minimum needed so the same migration runs on vanilla Postgres.
-- ----------------------------------------------------------------------------

do $bootstrap$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin noinherit;
  end if;
end
$bootstrap$;

do $bootstrap$
begin
  if not exists (
    select 1
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'auth'
       and p.proname = 'uid'
  ) then
    execute 'create schema if not exists auth';
    execute 'grant usage on schema auth to public';
    execute $fn$
      create function auth.uid()
      returns uuid
      language sql
      stable
      as $body$
        select nullif(
          coalesce(
            current_setting('request.jwt.claim.sub', true),
            nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
          ),
          ''
        )::uuid
      $body$;
    $fn$;
  end if;
end
$bootstrap$;

grant usage on schema public to authenticated;

-- ----------------------------------------------------------------------------
-- 1. Shared helper functions
-- ----------------------------------------------------------------------------

-- Server wall clock in epoch milliseconds. Used for jam anchors and joins.
create or replace function public.server_timestamp_ms()
returns bigint
language sql
volatile
set search_path = ''
as $$
  select (extract(epoch from clock_timestamp()) * 1000)::bigint;
$$;

-- Generic BEFORE UPDATE trigger: keeps updated_at honest on every write path
-- (backend, RPC, or direct Data API).
create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- ----------------------------------------------------------------------------
-- 2. Tables
-- ----------------------------------------------------------------------------

-- 2.1 Users ------------------------------------------------------------------

create table public.users (
  id uuid primary key default gen_random_uuid(),
  username text not null,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint users_username_key unique (username),
  constraint users_username_format check (username ~ '^[a-z0-9_]{3,24}$'),
  constraint users_avatar_url_https check (avatar_url is null or avatar_url ~* '^https://')
);

comment on table public.users is 'Public profile. Credentials live in auth_identities.';
comment on column public.users.username is 'Lowercase handle, 3-24 chars of [a-z0-9_]; unique and URL-safe.';

-- 2.2 Auth (supporting tables for JWT email + Apple Sign-In with refresh) -----

create table public.auth_identities (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  provider text not null,
  provider_user_id text not null,
  email text,
  password_hash text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint auth_identities_provider_check check (provider in ('email', 'apple')),
  constraint auth_identities_provider_subject_key unique (provider, provider_user_id),
  constraint auth_identities_email_format check (
    email is null or email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
  ),
  constraint auth_identities_provider_fields_check check (
    (provider = 'email' and email is not null and password_hash is not null and provider_user_id = lower(email))
    or (provider = 'apple' and password_hash is null)
  )
);

-- One account per verified email even across providers (prevents shadow accounts).
create unique index auth_identities_email_key
  on public.auth_identities (lower(email))
  where email is not null;

create index auth_identities_user_id_idx on public.auth_identities (user_id);

comment on table public.auth_identities is
  'Login identities. provider_user_id = lower(email) for email, Apple `sub` for apple. password_hash is argon2id (null for Apple).';

create table public.refresh_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users (id) on delete cascade,
  family_id uuid not null,
  token_hash text not null,
  expires_at timestamptz not null,
  revoked_at timestamptz,
  replaced_by_token_id uuid references public.refresh_tokens (id) on delete set null,
  user_agent text,
  created_at timestamptz not null default now(),
  constraint refresh_tokens_token_hash_key unique (token_hash),
  constraint refresh_tokens_hash_format check (token_hash ~ '^[0-9a-f]{64}$'),
  constraint refresh_tokens_expiry_check check (expires_at > created_at)
);

create index refresh_tokens_user_id_idx on public.refresh_tokens (user_id);
create index refresh_tokens_family_id_idx on public.refresh_tokens (family_id);
create index refresh_tokens_expires_at_idx on public.refresh_tokens (expires_at);

comment on table public.refresh_tokens is
  'Rotating opaque refresh tokens. token_hash = sha256 hex of the token. A row in a family being replayed revokes the whole family.';

-- 2.3 Friendships --------------------------------------------------------------

create table public.friendships (
  user_id uuid not null references public.users (id) on delete cascade,
  friend_id uuid not null references public.users (id) on delete cascade,
  status text not null default 'pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  accepted_at timestamptz,
  primary key (user_id, friend_id),
  constraint friendships_no_self check (user_id <> friend_id),
  constraint friendships_status_check check (status in ('pending', 'accepted')),
  constraint friendships_accepted_at_check check ((status = 'accepted') = (accepted_at is not null))
);

-- One row per unordered pair, regardless of who asked. Makes reverse-request
-- races a unique violation the backend resolves as "accept the pending request".
create unique index friendships_unique_pair_idx
  on public.friendships (least(user_id, friend_id), greatest(user_id, friend_id));

create index friendships_friend_id_idx on public.friendships (friend_id, status);

comment on table public.friendships is
  'Directed request row: user_id = requester, friend_id = addressee. status=accepted makes the pair friends in both directions.';

-- 2.4 Now playing --------------------------------------------------------------

create table public.now_playing (
  user_id uuid primary key references public.users (id) on delete cascade,
  track_id text not null,
  title text not null,
  artist text not null,
  artwork_url text,
  duration_ms integer,
  source_type text not null,
  progress_ms integer not null default 0,
  is_playing boolean not null default false,
  updated_at timestamptz not null default now(),
  constraint now_playing_source_type_check check (source_type in ('apple_music', 'subsonic', 'local')),
  constraint now_playing_progress_check check (progress_ms >= 0),
  constraint now_playing_duration_check check (duration_ms is null or duration_ms > 0)
);

create index now_playing_updated_at_idx on public.now_playing (updated_at desc);

comment on table public.now_playing is
  'Latest playback snapshot per user. Live position at server time T = is_playing ? progress_ms + (T - updated_at) : progress_ms.';

-- 2.5 Communities --------------------------------------------------------------

create table public.communities (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text,
  avatar_url text,
  created_by uuid references public.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint communities_name_length check (char_length(btrim(name)) between 1 and 80),
  constraint communities_description_length check (description is null or char_length(description) <= 500)
);

create unique index communities_name_key on public.communities (lower(btrim(name)));

create table public.community_members (
  community_id uuid not null references public.communities (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  role text not null default 'member',
  unread_count integer not null default 0,
  last_read_at timestamptz,
  joined_at timestamptz not null default now(),
  primary key (community_id, user_id),
  constraint community_members_role_check check (role in ('owner', 'admin', 'member')),
  constraint community_members_unread_check check (unread_count >= 0)
);

create index community_members_user_id_idx on public.community_members (user_id);

comment on column public.community_members.unread_count is
  'Per-member unread message count. Total badge = sum(unread_count) across the user''s memberships (see mark_community_read).';

create table public.community_messages (
  id bigint generated always as identity primary key,
  community_id uuid not null references public.communities (id) on delete cascade,
  author_id uuid not null references public.users (id) on delete cascade,
  body text not null,
  created_at timestamptz not null default now(),
  constraint community_messages_body_length check (char_length(btrim(body)) between 1 and 2000)
);

create index community_messages_feed_idx
  on public.community_messages (community_id, created_at desc, id desc);
create index community_messages_author_idx on public.community_messages (author_id);

-- 2.6 Jams ---------------------------------------------------------------------

create table public.jam_rooms (
  id uuid primary key default gen_random_uuid(),
  code text not null,
  host_id uuid not null references public.users (id) on delete cascade,
  control_mode text not null default 'host_only',
  current_track_id text,
  current_track_title text,
  current_track_artist text,
  current_track_artwork_url text,
  current_track_duration_ms integer,
  current_source_type text,
  position_ms integer not null default 0,
  started_at_ms bigint not null default public.server_timestamp_ms(),
  is_playing boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  closed_at timestamptz,
  constraint jam_rooms_code_key unique (code),
  constraint jam_rooms_code_format check (code ~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{6}$'),
  constraint jam_rooms_control_mode_check check (control_mode in ('host_only', 'collaborative')),
  constraint jam_rooms_source_type_check check (
    current_source_type is null or current_source_type in ('apple_music', 'subsonic', 'local')
  ),
  constraint jam_rooms_position_check check (position_ms >= 0),
  constraint jam_rooms_duration_check check (current_track_duration_ms is null or current_track_duration_ms > 0),
  constraint jam_rooms_started_at_check check (started_at_ms > 0),
  constraint jam_rooms_playing_requires_track check (not is_playing or current_track_id is not null),
  constraint jam_rooms_track_requires_metadata check (
    current_track_id is null
    or (current_track_title is not null and current_track_artist is not null and current_source_type is not null)
  ),
  constraint jam_rooms_closed_at_check check (closed_at is null or closed_at >= created_at)
);

create index jam_rooms_host_id_idx on public.jam_rooms (host_id);
create index jam_rooms_active_idx on public.jam_rooms (updated_at desc) where closed_at is null;

comment on column public.jam_rooms.code is
  'Six characters from the 31-symbol ambiguity-free alphabet [ABCDEFGHJKMNPQRSTUVWXYZ23456789]; assigned by trigger, immutable.';
comment on column public.jam_rooms.position_ms is
  'Track offset in ms sampled at started_at_ms. See the playback clock contract in the file header.';
comment on column public.jam_rooms.started_at_ms is
  'Server epoch ms at which the current track anchor (position_ms) was taken. Re-anchored on every play/pause/seek/skip.';

create table public.jam_participants (
  room_id uuid not null references public.jam_rooms (id) on delete cascade,
  user_id uuid not null references public.users (id) on delete cascade,
  joined_at timestamptz not null default now(),
  constraint jam_participants_pkey primary key (room_id, user_id)
);

create index jam_participants_user_id_idx on public.jam_participants (user_id);

-- Upcoming tracks so `jam:control` skip has a deterministic next track.
create table public.jam_queue (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.jam_rooms (id) on delete cascade,
  position integer not null,
  track_id text not null,
  title text not null,
  artist text not null,
  artwork_url text,
  duration_ms integer,
  source_type text not null,
  added_by uuid references public.users (id) on delete set null,
  created_at timestamptz not null default now(),
  constraint jam_queue_position_check check (position >= 0),
  constraint jam_queue_duration_check check (duration_ms is null or duration_ms > 0),
  constraint jam_queue_source_type_check check (source_type in ('apple_music', 'subsonic', 'local'))
);

create index jam_queue_room_idx on public.jam_queue (room_id, position, created_at);

-- ----------------------------------------------------------------------------
-- 3. Domain functions (triggers + RPCs)
-- ----------------------------------------------------------------------------

-- Uniform 6-char code draw from random UUID bytes. Bytes >= 248 are rejected so
-- `byte % 31` has no modulo bias (31 * 8 = 248). Collisions and concurrent
-- inserts are caught by jam_rooms_code_key; callers retry on SQLSTATE 23505.
create or replace function public.generate_jam_code()
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  c_base constant integer := 31;
  c_max_byte constant integer := 248;
  v_attempt integer := 0;
  v_code text;
  v_bytes bytea;
  v_i integer;
  v_byte integer;
begin
  loop
    v_attempt := v_attempt + 1;
    v_code := '';
    v_bytes := uuid_send(gen_random_uuid());

    for v_i in 0..15 loop
      v_byte := get_byte(v_bytes, v_i);
      continue when v_byte >= c_max_byte;
      v_code := v_code || substr(c_alphabet, 1 + (v_byte % c_base), 1);
      exit when length(v_code) = 6;
    end loop;

    if length(v_code) = 6
       and not exists (select 1 from public.jam_rooms r where r.code = v_code) then
      return v_code;
    end if;

    if v_attempt >= 32 then
      raise exception 'unable to allocate a unique jam code' using errcode = 'P0001';
    end if;
  end loop;
end;
$$;

create or replace function public.enforce_friendship_invariants()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.user_id <> old.user_id or new.friend_id <> old.friend_id then
    raise exception 'friendship participants are immutable' using errcode = '23514';
  end if;
  if old.status = 'accepted' and new.status <> 'accepted' then
    raise exception 'accepted friendship cannot revert to pending' using errcode = '23514';
  end if;
  if new.status = 'accepted' and old.status <> 'accepted' then
    new.accepted_at := now();
  end if;
  return new;
end;
$$;

create or replace function public.enforce_jam_room_invariants()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.code is null then
      new.code := public.generate_jam_code();
    end if;
    if new.closed_at is not null then
      raise exception 'jam room cannot be created closed' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.id <> old.id
     or new.code <> old.code
     or new.host_id <> old.host_id
     or new.created_at <> old.created_at then
    raise exception 'jam room identity columns are immutable' using errcode = '23514';
  end if;

  if old.closed_at is not null and new.closed_at is distinct from old.closed_at then
    raise exception 'closed jam room cannot be reopened' using errcode = '23514';
  end if;

  return new;
end;
$$;

-- Community creator becomes owner member atomically.
create or replace function public.add_community_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.created_by is not null then
    insert into public.community_members (community_id, user_id, role)
    values (new.id, new.created_by, 'owner')
    on conflict (community_id, user_id) do nothing;
  end if;
  return new;
end;
$$;

-- The host is always a participant, so participant lists and socket-room
-- membership have a single source of truth.
create or replace function public.add_jam_host_participant()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.jam_participants (room_id, user_id)
  values (new.id, new.host_id)
  on conflict on constraint jam_participants_pkey do nothing;
  return null;
end;
$$;

-- Every new message bumps unread_count for all members except the author.
create or replace function public.bump_community_unread()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.community_members m
     set unread_count = m.unread_count + 1
   where m.community_id = new.community_id
     and m.user_id <> new.author_id;
  return null;
end;
$$;

-- Clears the caller's unread counter for one community and returns the new
-- total unread badge (sum across all of the caller's communities).
create or replace function public.mark_community_read(p_community_id uuid)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_total integer;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;

  update public.community_members m
     set unread_count = 0,
         last_read_at = clock_timestamp()
   where m.community_id = p_community_id
     and m.user_id = v_uid;

  select coalesce(sum(m.unread_count), 0)::integer
    into v_total
    from public.community_members m
   where m.user_id = v_uid;

  return v_total;
end;
$$;

-- ----------------------------------------------------------------------------
-- 4. RLS helper functions (SECURITY DEFINER so policies never recurse)
-- ----------------------------------------------------------------------------

-- Raw pair check; internal only (not granted to clients).
create or replace function public.are_friends(p_user_id uuid, p_other_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.friendships f
     where f.status = 'accepted'
       and (
         (f.user_id = p_user_id and f.friend_id = p_other_id)
         or (f.user_id = p_other_id and f.friend_id = p_user_id)
       )
  );
$$;

create or replace function public.is_friend(p_other_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.are_friends(auth.uid(), p_other_id);
$$;

-- True for any friendship row in either direction, pending or accepted.
-- Lets requesters/addressees see each other's profile while a request is open.
create or replace function public.has_friendship_with(p_other_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.friendships f
     where (f.user_id = auth.uid() and f.friend_id = p_other_id)
        or (f.friend_id = auth.uid() and f.user_id = p_other_id)
  );
$$;

create or replace function public.is_community_member(p_community_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.community_members m
     where m.community_id = p_community_id
       and m.user_id = auth.uid()
  );
$$;

create or replace function public.is_community_owner(p_community_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.community_members m
     where m.community_id = p_community_id
       and m.user_id = auth.uid()
       and m.role = 'owner'
  );
$$;

create or replace function public.shares_community_with(p_other_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.community_members me
      join public.community_members them on them.community_id = me.community_id
     where me.user_id = auth.uid()
       and them.user_id = p_other_id
  );
$$;

create or replace function public.is_jam_host(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.jam_rooms r
     where r.id = p_room_id
       and r.host_id = auth.uid()
  );
$$;

create or replace function public.is_jam_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.jam_participants p
     where p.room_id = p_room_id
       and p.user_id = auth.uid()
  ) or public.is_jam_host(p_room_id);
$$;

create or replace function public.is_jam_open(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.jam_rooms r
     where r.id = p_room_id
       and r.closed_at is null
  );
$$;

-- Atomic join-by-code: validates the room, records participation and returns
-- the room's playback anchor together with the server timestamp sampled in the
-- same statement. Errors: 28000 not_authenticated, P0002 jam_not_found,
-- P0001 jam_closed. The row lock serializes concurrent joins with host updates
-- so the returned anchor is never torn.
create or replace function public.join_jam_by_code(p_code text)
returns table (
  room_id uuid,
  code text,
  host_id uuid,
  control_mode text,
  current_track_id text,
  current_track_title text,
  current_track_artist text,
  current_track_artwork_url text,
  current_track_duration_ms integer,
  current_source_type text,
  position_ms integer,
  started_at_ms bigint,
  is_playing boolean,
  joined_at timestamptz,
  server_timestamp_ms bigint
)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_room public.jam_rooms%rowtype;
  v_joined_at timestamptz;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;

  select r.*
    into v_room
    from public.jam_rooms r
   where r.code = upper(btrim(p_code))
     for update;

  if not found then
    raise exception 'jam_not_found' using errcode = 'P0002';
  end if;

  if v_room.closed_at is not null then
    raise exception 'jam_closed' using errcode = 'P0001';
  end if;

  -- Named constraint target: bare column names here would be ambiguous with
  -- the OUT parameters of this RETURNS TABLE function.
  insert into public.jam_participants (room_id, user_id)
  values (v_room.id, v_uid)
  on conflict on constraint jam_participants_pkey do nothing;

  select p.joined_at
    into v_joined_at
    from public.jam_participants p
   where p.room_id = v_room.id
     and p.user_id = v_uid;

  return query
  select
    v_room.id,
    v_room.code,
    v_room.host_id,
    v_room.control_mode,
    v_room.current_track_id,
    v_room.current_track_title,
    v_room.current_track_artist,
    v_room.current_track_artwork_url,
    v_room.current_track_duration_ms,
    v_room.current_source_type,
    v_room.position_ms,
    v_room.started_at_ms,
    v_room.is_playing,
    v_joined_at,
    public.server_timestamp_ms();
end;
$$;

-- ----------------------------------------------------------------------------
-- 5. Triggers
-- ----------------------------------------------------------------------------

create trigger users_set_updated_at
  before update on public.users
  for each row execute function public.set_updated_at();

create trigger auth_identities_set_updated_at
  before update on public.auth_identities
  for each row execute function public.set_updated_at();

create trigger friendships_enforce_invariants
  before update on public.friendships
  for each row execute function public.enforce_friendship_invariants();

create trigger friendships_set_updated_at
  before update on public.friendships
  for each row execute function public.set_updated_at();

create trigger now_playing_set_updated_at
  before update on public.now_playing
  for each row execute function public.set_updated_at();

create trigger communities_add_owner
  after insert on public.communities
  for each row execute function public.add_community_owner();

create trigger communities_set_updated_at
  before update on public.communities
  for each row execute function public.set_updated_at();

create trigger community_messages_bump_unread
  after insert on public.community_messages
  for each row execute function public.bump_community_unread();

create trigger jam_rooms_enforce_invariants
  before insert or update on public.jam_rooms
  for each row execute function public.enforce_jam_room_invariants();

create trigger jam_rooms_add_host_participant
  after insert on public.jam_rooms
  for each row execute function public.add_jam_host_participant();

create trigger jam_rooms_set_updated_at
  before update on public.jam_rooms
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- 6. Row Level Security
-- ----------------------------------------------------------------------------

alter table public.users enable row level security;
alter table public.auth_identities enable row level security;
alter table public.refresh_tokens enable row level security;
alter table public.friendships enable row level security;
alter table public.now_playing enable row level security;
alter table public.communities enable row level security;
alter table public.community_members enable row level security;
alter table public.community_messages enable row level security;
alter table public.jam_rooms enable row level security;
alter table public.jam_participants enable row level security;
alter table public.jam_queue enable row level security;

-- 6.1 users -------------------------------------------------------------------

create policy users_select_visible_profiles
  on public.users
  for select
  to authenticated
  using (
    id = auth.uid()
    or public.has_friendship_with(id)
    or public.shares_community_with(id)
  );

create policy users_update_self
  on public.users
  for update
  to authenticated
  using (id = auth.uid())
  with check (id = auth.uid());

-- 6.2 auth_identities, refresh_tokens ----------------------------------------
-- RLS enabled, zero policies: only the owner / service role can read or write.

-- 6.3 friendships ----------------------------------------------------------------

create policy friendships_select_participants
  on public.friendships
  for select
  to authenticated
  using (user_id = auth.uid() or friend_id = auth.uid());

-- Requester opens a pending request. Insert grant excludes `status`, so the
-- default 'pending' and the WITH CHECK are the only reachable state.
create policy friendships_insert_requester
  on public.friendships
  for insert
  to authenticated
  with check (user_id = auth.uid() and status = 'pending' and accepted_at is null);

-- Only the addressee can accept, and only from pending -> accepted.
create policy friendships_update_addressee_accept
  on public.friendships
  for update
  to authenticated
  using (friend_id = auth.uid() and status = 'pending')
  with check (friend_id = auth.uid() and status = 'accepted');

-- Either side may cancel, decline, or unfriend.
create policy friendships_delete_participant
  on public.friendships
  for delete
  to authenticated
  using (user_id = auth.uid() or friend_id = auth.uid());

-- 6.4 now_playing ------------------------------------------------------------------

create policy now_playing_select_self_or_friend
  on public.now_playing
  for select
  to authenticated
  using (user_id = auth.uid() or public.is_friend(user_id));

create policy now_playing_insert_self
  on public.now_playing
  for insert
  to authenticated
  with check (user_id = auth.uid());

create policy now_playing_update_self
  on public.now_playing
  for update
  to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

create policy now_playing_delete_self
  on public.now_playing
  for delete
  to authenticated
  using (user_id = auth.uid());

-- 6.5 communities ------------------------------------------------------------------

-- `created_by = auth.uid()` is required in addition to membership: Postgres
-- applies the SELECT policy to `INSERT ... RETURNING`, and the owner-membership
-- trigger only fires after the RETURNING row is evaluated.
create policy communities_select_members
  on public.communities
  for select
  to authenticated
  using (created_by = auth.uid() or public.is_community_member(id));

-- Creator is inserted as owner member by the communities_add_owner trigger.
create policy communities_insert_creator
  on public.communities
  for insert
  to authenticated
  with check (created_by = auth.uid());

create policy communities_update_owner
  on public.communities
  for update
  to authenticated
  using (public.is_community_owner(id))
  with check (public.is_community_owner(id));

create policy community_members_select_same_community
  on public.community_members
  for select
  to authenticated
  using (public.is_community_member(community_id));

-- Members may only touch their own row, and column grants restrict that to
-- unread_count and last_read_at (i.e. mark-as-read).
create policy community_members_update_self
  on public.community_members
  for update
  to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

create policy community_members_delete_self
  on public.community_members
  for delete
  to authenticated
  using (user_id = auth.uid());

create policy community_messages_select_members
  on public.community_messages
  for select
  to authenticated
  using (public.is_community_member(community_id));

create policy community_messages_insert_member
  on public.community_messages
  for insert
  to authenticated
  with check (author_id = auth.uid() and public.is_community_member(community_id));

-- 6.6 jams ---------------------------------------------------------------------------

-- `host_id = auth.uid()` is inlined (not only via is_jam_member) because the
-- SELECT policy also guards `INSERT ... RETURNING`, where subqueries cannot yet
-- see the row being inserted.
create policy jam_rooms_select_members
  on public.jam_rooms
  for select
  to authenticated
  using (host_id = auth.uid() or public.is_jam_member(id));

create policy jam_rooms_insert_host
  on public.jam_rooms
  for insert
  to authenticated
  with check (host_id = auth.uid());

-- Host, or any participant while control_mode = 'collaborative' and the room is
-- open. The predicates are written inline against the row's own columns (not
-- only through a helper) because WITH CHECK must see the NEW values: a
-- collaborator flipping the room to host_only then fails the check and the
-- update is rejected. closed_at is deliberately absent from WITH CHECK so the
-- owner/service role remains the only writer that can close a room.
create policy jam_rooms_update_controller
  on public.jam_rooms
  for update
  to authenticated
  using (
    closed_at is null
    and (
      host_id = auth.uid()
      or (control_mode = 'collaborative' and public.is_jam_member(id))
    )
  )
  with check (
    host_id = auth.uid()
    or (control_mode = 'collaborative' and public.is_jam_member(id))
  );

-- Rows are created by the jam_rooms_add_host_participant trigger (host) and
-- join_jam_by_code (joiners); clients have no INSERT grant. Members can see who
-- else is in the room; either leave or (as host) remove someone.
create policy jam_participants_select_room_members
  on public.jam_participants
  for select
  to authenticated
  using (public.is_jam_member(room_id));

create policy jam_participants_delete_self_or_host
  on public.jam_participants
  for delete
  to authenticated
  using (user_id = auth.uid() or public.is_jam_host(room_id));

create policy jam_queue_select_room_members
  on public.jam_queue
  for select
  to authenticated
  using (public.is_jam_member(room_id));

create policy jam_queue_insert_room_members
  on public.jam_queue
  for insert
  to authenticated
  with check (
    added_by = auth.uid()
    and public.is_jam_member(room_id)
    and public.is_jam_open(room_id)
  );

create policy jam_queue_delete_host_or_adder
  on public.jam_queue
  for delete
  to authenticated
  using (public.is_jam_host(room_id) or (added_by = auth.uid() and public.is_jam_member(room_id)));

-- ----------------------------------------------------------------------------
-- 7. Privileges (deny by default, then least-privilege grants for RLS path)
-- ----------------------------------------------------------------------------

revoke all on table
  public.users,
  public.auth_identities,
  public.refresh_tokens,
  public.friendships,
  public.now_playing,
  public.communities,
  public.community_members,
  public.community_messages,
  public.jam_rooms,
  public.jam_participants,
  public.jam_queue
from anon, authenticated;

revoke all on sequence public.community_messages_id_seq from anon, authenticated;

-- users: read visible profiles, edit own username/avatar.
grant select on public.users to authenticated;
grant update (username, avatar_url) on public.users to authenticated;

-- auth_identities, refresh_tokens: no grants to anon/authenticated.

-- friendships: read own pairs, send pending request, accept as addressee, delete own pairs.
grant select, delete on public.friendships to authenticated;
grant insert (user_id, friend_id) on public.friendships to authenticated;
grant update (status) on public.friendships to authenticated;

-- now_playing: owner-controlled snapshot; row visibility comes from RLS.
grant select, insert, update, delete on public.now_playing to authenticated;

-- communities: members read, authenticated users create (become owner), owners edit.
grant select on public.communities to authenticated;
grant insert (name, description, avatar_url, created_by) on public.communities to authenticated;
grant update (name, description, avatar_url) on public.communities to authenticated;

-- community_members: members read, self mark-as-read, self leave. Joining is a backend action.
grant select, delete on public.community_members to authenticated;
grant update (unread_count, last_read_at) on public.community_members to authenticated;

-- community_messages: members read and post; the trigger maintains unread_count.
grant select on public.community_messages to authenticated;
grant insert (community_id, author_id, body) on public.community_messages to authenticated;
grant usage, select on sequence public.community_messages_id_seq to authenticated;

-- jam_rooms: members read; host creates; playback columns editable only when
-- the jam_rooms_update_controller policy passes. code/host_id/closed_at/timestamps
-- have no update grant.
grant select on public.jam_rooms to authenticated;
grant insert (
  host_id,
  control_mode,
  current_track_id,
  current_track_title,
  current_track_artist,
  current_track_artwork_url,
  current_track_duration_ms,
  current_source_type,
  position_ms,
  started_at_ms,
  is_playing
) on public.jam_rooms to authenticated;
grant update (
  control_mode,
  current_track_id,
  current_track_title,
  current_track_artist,
  current_track_artwork_url,
  current_track_duration_ms,
  current_source_type,
  position_ms,
  started_at_ms,
  is_playing
) on public.jam_rooms to authenticated;

-- jam_participants: members read, self leave / host removes. Joins only via join_jam_by_code.
grant select, delete on public.jam_participants to authenticated;

-- jam_queue: members read, add to open rooms, remove own entries; host removes any.
grant select, delete on public.jam_queue to authenticated;
grant insert (
  room_id,
  position,
  track_id,
  title,
  artist,
  artwork_url,
  duration_ms,
  source_type,
  added_by
) on public.jam_queue to authenticated;

-- Function privileges: strip PostgreSQL's default PUBLIC execute first.
revoke all on function public.server_timestamp_ms() from public, anon;
revoke all on function public.set_updated_at() from public, anon, authenticated;
revoke all on function public.generate_jam_code() from public, anon;
revoke all on function public.enforce_friendship_invariants() from public, anon, authenticated;
revoke all on function public.enforce_jam_room_invariants() from public, anon, authenticated;
revoke all on function public.add_community_owner() from public, anon, authenticated;
revoke all on function public.add_jam_host_participant() from public, anon, authenticated;
revoke all on function public.bump_community_unread() from public, anon, authenticated;
revoke all on function public.are_friends(uuid, uuid) from public, anon, authenticated;
revoke all on function public.is_friend(uuid) from public, anon;
revoke all on function public.has_friendship_with(uuid) from public, anon;
revoke all on function public.is_community_member(uuid) from public, anon;
revoke all on function public.is_community_owner(uuid) from public, anon;
revoke all on function public.shares_community_with(uuid) from public, anon;
revoke all on function public.is_jam_host(uuid) from public, anon;
revoke all on function public.is_jam_member(uuid) from public, anon;
revoke all on function public.is_jam_open(uuid) from public, anon;
revoke all on function public.join_jam_by_code(text) from public, anon;
revoke all on function public.mark_community_read(uuid) from public, anon;

-- Execute grants needed by RLS policy evaluation and client-callable RPCs.
grant execute on function public.server_timestamp_ms() to authenticated;
grant execute on function public.generate_jam_code() to authenticated; -- called by the BEFORE INSERT trigger as invoker
grant execute on function public.is_friend(uuid) to authenticated;
grant execute on function public.has_friendship_with(uuid) to authenticated;
grant execute on function public.is_community_member(uuid) to authenticated;
grant execute on function public.is_community_owner(uuid) to authenticated;
grant execute on function public.shares_community_with(uuid) to authenticated;
grant execute on function public.is_jam_host(uuid) to authenticated;
grant execute on function public.is_jam_member(uuid) to authenticated;
grant execute on function public.is_jam_open(uuid) to authenticated;
grant execute on function public.join_jam_by_code(text) to authenticated;
grant execute on function public.mark_community_read(uuid) to authenticated;

commit;
