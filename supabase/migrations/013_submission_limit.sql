do $migration$
declare
 src text := pg_get_functiondef('public.submit_restaurant_v8_private(jsonb)'::regprocedure);
 old_limit text := $a$created_at>now()-interval '1 day')>=5 then raise exception '投稿は1日5件までです';$a$;
 cooldown text := $b$if (select count(*) from public.submissions where submitter_id=uid and created_at>now()-interval '60 seconds')>0 then raise exception '次の投稿まで1分お待ちください'; end if;$b$;
begin
 if strpos(src,old_limit)=0 or strpos(src,cooldown)=0 then raise exception 'Unexpected submission rules'; end if;
 execute replace(replace(src,old_limit,$a$created_at>now()-interval '24 hours')>=50 then raise exception '投稿は直近24時間で50件までです';$a$),cooldown,'');
end $migration$;
