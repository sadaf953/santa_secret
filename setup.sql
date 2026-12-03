-- Secret Santa: run this once in Supabase → SQL Editor (project twjmgpccclcmczhvhvzy)
-- Edit the 5 names in the INSERT near the bottom before running.

create table if not exists public.santa_players (
  name        text primary key,
  claimed     boolean not null default false,
  assigned_to text unique references public.santa_players(name),
  claimed_at  timestamptz
);

-- Lock the table: the website can't read or write it directly,
-- only through the two functions below.
alter table public.santa_players enable row level security;
revoke all on public.santa_players from anon, authenticated;

-- Who's playing and who has already spun (never reveals who got whom)
create or replace function public.santa_status()
returns table(name text, claimed boolean, taken boolean)
language sql security definer set search_path = public as $$
  select p.name,
         p.claimed,
         exists(select 1 from santa_players q where q.assigned_to = p.name) as taken
  from santa_players p
  order by p.name;
$$;

-- One spin per person. The server picks the result so nobody can cheat.
create or replace function public.santa_spin(p_name text)
returns text
language plpgsql security definer set search_path = public as $$
declare
  me          santa_players;
  candidates  text[];
  last_giver  text;
  pick        text;
begin
  -- serialize spins so two people can't land on the same name
  lock table santa_players in exclusive mode;

  select * into me from santa_players where name = p_name;
  if not found then raise exception 'Unknown name'; end if;
  if me.claimed then raise exception 'This name has already spun'; end if;

  -- free names that aren't me
  select array_agg(p.name) into candidates
  from santa_players p
  where p.name <> p_name
    and not exists (select 1 from santa_players q where q.assigned_to = p.name);

  -- avoid a dead end: if only one other person is still to spin and their
  -- name is still free, I must take it, or they'd be left with only themselves
  select p.name into last_giver
  from santa_players p
  where not p.claimed and p.name <> p_name;

  if (select count(*) from santa_players where not claimed) = 2
     and last_giver = any(candidates) then
    pick := last_giver;
  else
    pick := candidates[1 + floor(random() * array_length(candidates, 1))::int];
  end if;

  update santa_players
     set claimed = true, assigned_to = pick, claimed_at = now()
   where name = p_name;

  return pick;
end;
$$;

revoke all on function public.santa_status() from public;
revoke all on function public.santa_spin(text) from public;
grant execute on function public.santa_status() to anon;
grant execute on function public.santa_spin(text) to anon;

-- The 5 players
insert into public.santa_players (name) values
  ('MS'), ('MT'), ('NK'), ('LD'), ('MLUD')
on conflict do nothing;

-- ── Handy later ───────────────────────────────────────────────
-- See who got whom (only you, in the SQL editor):
--   select name, assigned_to from santa_players order by claimed_at;
-- Restart the whole game:
--   update santa_players set assigned_to = null, claimed = false, claimed_at = null;
