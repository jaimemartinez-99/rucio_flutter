begin;

create table if not exists rucio.character_blocks (
  user_id uuid not null references auth.users on delete cascade,
  book_id uuid not null references rucio.books on delete cascade,
  start_offset integer not null check (start_offset >= 0),
  end_offset integer not null check (end_offset > start_offset),
  digest text not null,
  entries jsonb not null check (jsonb_typeof(entries) = 'array'),
  usage jsonb not null,
  created_at timestamptz not null default now(),
  primary key(user_id, book_id, start_offset)
);

create table if not exists rucio.character_positions (
  user_id uuid not null references auth.users on delete cascade,
  book_id uuid not null references rucio.books on delete cascade,
  person text not null,
  x real not null,
  y real not null,
  primary key(user_id, book_id, person)
);

alter table rucio.character_blocks enable row level security;
alter table rucio.character_positions enable row level security;
revoke all on rucio.character_blocks, rucio.character_positions from public, anon, authenticated;
grant select,insert on rucio.character_blocks to authenticated;
grant select,insert,update,delete on rucio.character_positions to authenticated;

drop policy if exists own_blocks on rucio.character_blocks;
create policy own_blocks on rucio.character_blocks for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (
    select 1 from rucio.books b where b.id = book_id and b.user_id = (select auth.uid())
  ));
drop policy if exists own_positions on rucio.character_positions;
create policy own_positions on rucio.character_positions for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (
    select 1 from rucio.books b where b.id = book_id and b.user_id = (select auth.uid())
  ));

create table if not exists rucio.character_requests (
  user_id uuid not null references auth.users on delete cascade,
  day date not null default current_date,
  requests integer not null default 1,
  primary key(user_id, day)
);
alter table rucio.character_requests enable row level security;
revoke all on rucio.character_requests from public, anon, authenticated;

create or replace function rucio.reserve_character_request(book uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not exists(select 1 from rucio.books b where b.id = book and b.user_id = auth.uid()) then
    return false;
  end if;
  insert into rucio.character_requests as q (user_id) values (auth.uid())
  on conflict (user_id, day) do update set requests = q.requests + 1
  where q.requests < 150;
  return found;
end;
$$;
revoke all on function rucio.reserve_character_request(uuid) from public, anon;
grant execute on function rucio.reserve_character_request(uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
