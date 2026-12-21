begin;
create table if not exists rucio.character_versions (
 user_id uuid not null references auth.users on delete cascade,
 book_id uuid not null references rucio.books on delete cascade,
 end_offset integer not null check (end_offset > 0),
 title text not null check (char_length(title) between 1 and 120),
 whole_book boolean not null,
 positions jsonb not null default '{}' check (jsonb_typeof(positions)='object'),
 created_at timestamptz not null default now(),
 primary key (user_id,book_id,end_offset)
);
alter table rucio.character_versions enable row level security;
revoke all on rucio.character_versions from public,anon,authenticated;
grant select,insert,update(positions) on rucio.character_versions to authenticated;
drop policy if exists own_versions on rucio.character_versions;
create policy own_versions on rucio.character_versions for all to authenticated
using (user_id=(select auth.uid()))
with check (user_id=(select auth.uid()) and exists (
 select 1 from rucio.character_blocks b where b.user_id=(select auth.uid())
 and b.book_id=character_versions.book_id and b.end_offset=character_versions.end_offset
));
notify pgrst, 'reload schema';
commit;
