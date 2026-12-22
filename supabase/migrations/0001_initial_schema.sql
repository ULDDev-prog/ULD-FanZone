-- ULD Fan Zone: initial database structure
-- Results data (leagues, events, sets), XLD teams, and the fan prediction game.
-- Private member contact data and money live in separate tables that the public app cannot read.

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

create type series_type   as enum ('ULD', 'XLD');
create type event_status  as enum ('scheduled', 'live', 'final', 'cancelled');
create type round_kind    as enum ('qualifying', 'playdown', 'final');
create type answer_type   as enum ('team', 'over_under', 'yes_no', 'hitter');
create type question_open as enum ('before_event', 'after_set');
create type flag_kind     as enum ('no_member_match', 'possible_duplicate', 'sheet_mismatch', 'other');
create type flag_status   as enum ('open', 'resolved', 'dismissed');

-- ---------------------------------------------------------------------------
-- Reference lists
-- ---------------------------------------------------------------------------

create table leagues (
  id                  uuid primary key default gen_random_uuid(),
  name                text not null unique,
  tournament_director text,
  country             text not null default 'USA',
  created_at          timestamptz not null default now()
);

create table seasons (
  id         uuid primary key default gen_random_uuid(),
  label      text not null unique,          -- e.g. '2026-2027'
  starts_on  date not null,
  ends_on    date not null,
  check (ends_on > starts_on)
);

-- One locked division list for every league.
create table divisions (
  id         uuid primary key default gen_random_uuid(),
  name       text not null unique,
  sort_order int  not null default 0
);

-- ---------------------------------------------------------------------------
-- Hitters
-- ---------------------------------------------------------------------------

-- Public profile. The app assigns the id the first time it sees a hitter.
create table hitters (
  id           uuid primary key default gen_random_uuid(),
  display_name text not null,
  hometown     text,
  created_at   timestamptz not null default now()
);

-- Private: the Baseline member key (email or phone) and contact details.
-- Never exposed to the public app. Carries into the 2028 registration system.
create table hitter_private (
  hitter_id       uuid primary key references hitters(id) on delete cascade,
  member_key      text unique,               -- normalized email or phone from Baseline
  email           text,
  phone           text,
  membership      text,                      -- e.g. 'Active', as exported
  updated_at      timestamptz not null default now()
);

-- Every spelling of a name the app has matched to a hitter, so a
-- staff answer on the Flags screen is remembered for next time.
create table hitter_aliases (
  id               uuid primary key default gen_random_uuid(),
  hitter_id        uuid not null references hitters(id) on delete cascade,
  alias_normalized text not null unique,     -- lower case, single spaces
  source           text not null default 'match',
  created_at       timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Events and results
-- ---------------------------------------------------------------------------

create table events (
  id               uuid primary key default gen_random_uuid(),
  season_id        uuid not null references seasons(id),
  league_id        uuid references leagues(id),        -- null for majors/Worlds run by ULD
  series           series_type not null default 'ULD',
  name             text not null,
  venue            text,
  city             text,
  state            text,
  country          text not null default 'USA',
  event_date       date not null,
  is_major         boolean not null default false,
  calendar_ref     text unique,                        -- id from the ULD site Events Calendar
  results_sheet_id text,                               -- Google Sheet id of the league workbook
  results_tab      text,                               -- Event tab holding finals
  sim_altitude_ft  int,                                -- XLD: simulator altitude setting
  status           event_status not null default 'scheduled',
  created_at       timestamptz not null default now()
);

create index on events (event_date);

-- A hitter in one division at one event. One hitter can enter several divisions.
create table entries (
  id           uuid primary key default gen_random_uuid(),
  event_id     uuid not null references events(id) on delete cascade,
  hitter_id    uuid not null references hitters(id),
  division_id  uuid not null references divisions(id),
  group_number int,                                    -- hitting order, for "up next" alerts
  created_at   timestamptz not null default now(),
  unique (event_id, hitter_id, division_id)
);

create table rounds (
  id           uuid primary key default gen_random_uuid(),
  event_id     uuid not null references events(id) on delete cascade,
  kind         round_kind not null default 'qualifying',
  round_number int  not null default 1,
  unique (event_id, kind, round_number)
);

-- One set = six balls; only the longest ball is measured.
-- OB means all six balls were out of the grid. A set not hit has no row.
create table sets (
  id             uuid primary key default gen_random_uuid(),
  entry_id       uuid not null references entries(id) on delete cascade,
  round_id       uuid not null references rounds(id) on delete cascade,
  set_number     int  not null check (set_number between 1 and 20),
  distance_yards numeric(5,1) check (distance_yards > 0 and distance_yards < 600),
  is_ob          boolean not null default false,
  is_purchased   boolean not null default false,      -- extra set bought vs. included
  recorded_at    timestamptz not null default now(),
  unique (entry_id, round_id, set_number),
  check ((is_ob and distance_yards is null) or (not is_ob and distance_yards is not null))
);

create table results (
  entry_id      uuid primary key references entries(id) on delete cascade,
  division_rank int,
  points        int,
  is_winner     boolean not null default false
);

-- Private: pro money paid out.
create table payouts (
  entry_id   uuid primary key references entries(id) on delete cascade,
  pro_money  numeric(10,2) not null default 0
);

-- ---------------------------------------------------------------------------
-- XLD teams
-- ---------------------------------------------------------------------------

create table teams (
  id         uuid primary key default gen_random_uuid(),
  season_id  uuid not null references seasons(id),
  name       text not null,
  home_city  text,
  sponsor    text,
  unique (season_id, name)
);

create table team_rosters (
  team_id      uuid not null references teams(id) on delete cascade,
  event_id     uuid not null references events(id) on delete cascade,
  hitter_id    uuid not null references hitters(id),
  is_finalist  boolean not null default false,        -- top 4-5 who play the finals
  primary key (team_id, event_id, hitter_id)
);

-- Team score per set: combined yardage of the finalists, worst result dropped (OB counts as 0).
create view team_set_scores with (security_invoker = true) as
select
  tr.team_id,
  e.event_id,
  s.round_id,
  s.set_number,
  sum(coalesce(s.distance_yards, 0))                                        as gross_yards,
  min(coalesce(s.distance_yards, 0))                                        as dropped_yards,
  sum(coalesce(s.distance_yards, 0)) - min(coalesce(s.distance_yards, 0))   as team_yards,
  count(*)                                                                  as hitters_counted
from team_rosters tr
join entries e on e.event_id = tr.event_id and e.hitter_id = tr.hitter_id
join sets s    on s.entry_id = e.id
where tr.is_finalist
group by tr.team_id, e.event_id, s.round_id, s.set_number;

-- ---------------------------------------------------------------------------
-- Hitter stats (built from sets, nobody enters them)
-- ---------------------------------------------------------------------------

create view hitter_season_stats with (security_invoker = true) as
select
  h.id                                            as hitter_id,
  ev.season_id,
  count(s.id)                                     as sets_hit,
  count(s.id) filter (where s.is_ob)              as ob_sets,
  round(100.0 * count(s.id) filter (where s.is_ob) / nullif(count(s.id), 0), 1) as ob_set_rate_pct,
  max(s.distance_yards)                           as best_yards,
  round(avg(s.distance_yards), 1)                 as avg_yards_in_play
from hitters h
join entries e  on e.hitter_id = h.id
join events ev  on ev.id = e.event_id
join sets s     on s.entry_id = e.id
group by h.id, ev.season_id;

-- ---------------------------------------------------------------------------
-- Fan Zone
-- ---------------------------------------------------------------------------

create table fan_profiles (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  hitter_id    uuid unique references hitters(id),    -- set when a fan is also a hitter
  created_at   timestamptz not null default now()
);

create table pick_questions (
  id              uuid primary key default gen_random_uuid(),
  event_id        uuid not null references events(id) on delete cascade,
  prompt          text not null,
  answer_type     answer_type not null,
  line_value      numeric(5,1),                       -- e.g. 390 for over/under
  points          int not null default 25 check (points > 0),
  opens           question_open not null default 'before_event',
  opens_after_set int,
  locks_at        timestamptz,
  correct_option  uuid,                               -- set when graded
  graded_at       timestamptz,
  created_at      timestamptz not null default now()
);

create table pick_options (
  id          uuid primary key default gen_random_uuid(),
  question_id uuid not null references pick_questions(id) on delete cascade,
  label       text not null,
  team_id     uuid references teams(id),
  hitter_id   uuid references hitters(id),
  is_field    boolean not null default false          -- "The Field": anyone not listed yet
);

alter table pick_questions
  add constraint pick_questions_correct_option_fk
  foreign key (correct_option) references pick_options(id);

create table picks (
  id          uuid primary key default gen_random_uuid(),
  question_id uuid not null references pick_questions(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  option_id   uuid not null references pick_options(id),
  created_at  timestamptz not null default now(),
  unique (question_id, user_id)
);

create table fan_groups (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,
  invite_code text not null unique,
  owner_id    uuid not null references auth.users(id) on delete cascade,
  created_at  timestamptz not null default now()
);

create table fan_group_members (
  group_id  uuid not null references fan_groups(id) on delete cascade,
  user_id   uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);

-- ---------------------------------------------------------------------------
-- Staff tools
-- ---------------------------------------------------------------------------

create table flags (
  id          uuid primary key default gen_random_uuid(),
  kind        flag_kind not null,
  event_id    uuid references events(id) on delete cascade,
  details     jsonb not null default '{}',
  status      flag_status not null default 'open',
  created_at  timestamptz not null default now(),
  resolved_at timestamptz
);

-- Every read of a TD workbook or CSV upload, for troubleshooting.
create table import_log (
  id         uuid primary key default gen_random_uuid(),
  source     text not null,                           -- 'sheet' or 'csv'
  event_id   uuid references events(id) on delete set null,
  rows_seen  int,
  status     text not null,                           -- 'ok', 'flagged', 'error'
  message    text,
  read_at    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Access rules (row level security)
-- The app's server uses the service key and bypasses these.
-- Fans and visitors only get what is granted below.
-- ---------------------------------------------------------------------------

alter table leagues           enable row level security;
alter table seasons           enable row level security;
alter table divisions         enable row level security;
alter table hitters           enable row level security;
alter table hitter_private    enable row level security;
alter table hitter_aliases    enable row level security;
alter table events            enable row level security;
alter table entries           enable row level security;
alter table rounds            enable row level security;
alter table sets              enable row level security;
alter table results           enable row level security;
alter table payouts           enable row level security;
alter table teams             enable row level security;
alter table team_rosters      enable row level security;
alter table fan_profiles      enable row level security;
alter table pick_questions    enable row level security;
alter table pick_options      enable row level security;
alter table picks             enable row level security;
alter table fan_groups        enable row level security;
alter table fan_group_members enable row level security;
alter table flags             enable row level security;
alter table import_log        enable row level security;

-- Public results data: anyone can read.
create policy "public read" on leagues        for select using (true);
create policy "public read" on seasons        for select using (true);
create policy "public read" on divisions      for select using (true);
create policy "public read" on hitters        for select using (true);
create policy "public read" on events         for select using (true);
create policy "public read" on entries        for select using (true);
create policy "public read" on rounds         for select using (true);
create policy "public read" on sets           for select using (true);
create policy "public read" on results        for select using (true);
create policy "public read" on teams          for select using (true);
create policy "public read" on team_rosters   for select using (true);
create policy "public read" on pick_questions for select using (true);
create policy "public read" on pick_options   for select using (true);

-- hitter_private, hitter_aliases, payouts, flags and import_log get no policies:
-- only the app's server and staff tools can touch them.

-- Fans manage their own profile.
create policy "own profile read"   on fan_profiles for select using (auth.uid() = user_id);
create policy "own profile insert" on fan_profiles for insert with check (auth.uid() = user_id);
create policy "own profile update" on fan_profiles for update using (auth.uid() = user_id);

-- Fans see and make their own picks, only while the question is open.
create policy "own picks read" on picks for select using (auth.uid() = user_id);
create policy "own picks insert" on picks for insert with check (
  auth.uid() = user_id
  and exists (
    select 1 from pick_questions q
    where q.id = question_id
      and q.graded_at is null
      and (q.locks_at is null or q.locks_at > now())
  )
);
create policy "own picks update" on picks for update using (
  auth.uid() = user_id
  and exists (
    select 1 from pick_questions q
    where q.id = question_id
      and q.graded_at is null
      and (q.locks_at is null or q.locks_at > now())
  )
);

-- Groups: members see their groups and fellow members; anyone signed in can create one.
create function is_group_member(g uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select exists (select 1 from fan_group_members m where m.group_id = g and m.user_id = auth.uid());
$$;

create policy "members read group"   on fan_groups for select using (is_group_member(id) or owner_id = auth.uid());
create policy "create own group"     on fan_groups for insert with check (owner_id = auth.uid());
create policy "members read members" on fan_group_members for select using (is_group_member(group_id));
create policy "leave group"          on fan_group_members for delete using (user_id = auth.uid());
-- Joining by invite code goes through the app's server, which checks the code.

-- ---------------------------------------------------------------------------
-- Starting data
-- ---------------------------------------------------------------------------

insert into seasons (label, starts_on, ends_on) values
  ('2026-2027', '2026-11-01', '2027-12-31');

insert into divisions (name, sort_order) values
  ('OM', 10), ('OM Pro', 11), ('OW', 12), ('OW Pro', 13),
  ('M35', 20), ('M35 Pro', 21), ('M40', 22), ('M40 Pro', 23),
  ('M45', 24), ('M45 Pro', 25), ('M50', 26), ('M50 Pro', 27),
  ('M55', 28), ('M55 Pro', 29), ('M60', 30), ('M60 Pro', 31),
  ('M65', 32), ('M65 Pro', 33), ('M70', 34), ('M70 Pro', 35),
  ('W35', 40), ('W35 Pro', 41), ('W40', 42), ('W40 Pro', 43),
  ('W45', 44), ('W45 Pro', 45), ('W50', 46), ('W50 Pro', 47), ('W55', 48),
  ('U7 Boys', 60), ('U7 Girls', 61), ('U9 Boys', 62), ('U9 Girls', 63),
  ('U11 Boys', 64), ('U11 Girls', 65), ('U13 Boys', 66), ('U13 Girls', 67),
  ('U15 Boys', 68), ('U15 Girls', 69), ('U17 Boys', 70), ('U17 Girls', 71),
  ('Valor', 80), ('Sr Valor', 81), ('Open Adaptive', 82);
