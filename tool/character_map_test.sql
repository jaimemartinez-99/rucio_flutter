begin;
select set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
insert into auth.users(id) values(auth.uid());
select set_config('rucio.test_book',gen_random_uuid()::text,true);
insert into rucio.books (id, user_id, title, file_path)
values (current_setting('rucio.test_book')::uuid,auth.uid(),'Mapa de prueba','test.epub');
set local role authenticated;

do $$
declare
  book uuid := current_setting('rucio.test_book')::uuid;
  owner_id uuid := auth.uid();
begin
  if not rucio.reserve_character_request(book) then raise exception 'request failed'; end if;
  insert into rucio.character_blocks(user_id,book_id,start_offset,end_offset,digest,entries,usage)
  values(auth.uid(),book,0,10,'test','[]','{}');
  insert into rucio.character_positions(user_id,book_id,person,x,y)
  values(auth.uid(),book,'person',5,9)
  on conflict (user_id,book_id,person) do update set x=excluded.x;
  insert into rucio.character_versions(user_id,book_id,end_offset,title,whole_book)
  values(auth.uid(),book,10,'Mapa hasta capítulo 2',false);
  update rucio.character_versions set positions='{"p1":[1,2]}' where user_id=auth.uid() and book_id=book;
  if not found then raise exception 'cannot move characters'; end if;
  if (select count(*) from rucio.character_blocks where user_id=auth.uid() and book_id=book) <> 1
    then raise exception 'cannot read own map'; end if;
  perform set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
  if rucio.reserve_character_request(book) then raise exception 'book not owned'; end if;
  if exists(select from rucio.character_versions where book_id=book and user_id=owner_id)
    then raise exception 'version shared across accounts'; end if;
  if exists(select from rucio.character_blocks where book_id=book and user_id=owner_id) or exists(select from rucio.character_positions where book_id=book and user_id=owner_id)
    then raise exception 'map shared across accounts'; end if;
end;
$$;
rollback;
