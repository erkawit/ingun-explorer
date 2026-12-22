-- Supabase's API connection refuses an update without a where clause (pg-safeupdate), so the
-- moderator switches and the key change failed there, though not on a plain Postgres.
do $do$
declare src text := pg_get_functiondef('public.board_admin'::regproc); fixed text;
begin
  fixed := regexp_replace(src, '(update board\.settings set [^;]+);', '\1 where one;', 'g');
  if regexp_count(fixed, 'where one;') <> 5 then raise exception 'board_admin is not the expected version'; end if;
  execute fixed;
end $do$;
