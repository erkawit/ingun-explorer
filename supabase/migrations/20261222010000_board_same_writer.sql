-- The "already posted" check now looks only at the same writer. Across all writers, someone could
-- block a message by posting it first, and two people could not both reply "thank you".
do $do$
declare src text := pg_get_functiondef('public.board_post'::regproc);
  old constant text := 'where body = b and created_at'; new constant text := 'where author = me and body = b and created_at';
begin
  if strpos(src, old) = 0 then raise exception 'board_post is not the expected version'; end if;
  execute replace(src, old, new);
end $do$;
