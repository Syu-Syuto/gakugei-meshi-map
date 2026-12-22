begin;
-- Only the admin can read original records. The public view explicitly projects public fields.
alter policy restaurants_public_read on public.restaurants using(false);
alter policy submission_read on public.submissions using(public.is_admin());
alter table public.restaurants add column content_updated_at timestamptz;
update public.restaurants r set content_updated_at=greatest(r.created_at,r.verified_at,
 (select max(changed_at) from public.restaurant_edit_events where restaurant_id=r.id),
 (select max(reviewed_at) from public.submissions where restaurant_id=r.id and status='approved'));
alter table public.restaurants alter column content_updated_at set default now();
create function public.touch_meshi() returns trigger language plpgsql set search_path='' as $$
begin
 if tg_table_name='restaurants' then new.content_updated_at:=now();
 else update public.restaurants set content_updated_at=now() where id=new.restaurant_id; end if;
 return new;
end $$;
create trigger touch_shop before update on public.restaurants for each row execute function public.touch_meshi();
create trigger touch_vote after insert or update on public.recommendation_votes for each row execute function public.touch_meshi();
create trigger touch_menu after update on public.recommendation_groups for each row execute function public.touch_meshi();
create view public.listed_restaurants with (security_barrier=true) as
 select id,name,genre,address,lat,lng,walk_m,budget_yen,bicycle_parking,parking_note,google_maps_url,official_url,
 purposes,purpose_note,recommended_menu,menu_price_yen,highlight,is_published,content_updated_at
 from public.restaurants where is_published;
revoke all on public.listed_restaurants from public,anon,authenticated;
grant select on public.listed_restaurants to anon,authenticated;
alter policy reviews_read on public.reviews using(status='approved' and restaurant_id in (select id from public.listed_restaurants));

-- Do not return original submissions, author attributes or reviewer fields in detail responses.
alter function public.restaurant_extras(uuid) rename to extras_internal_14;
revoke all on function public.extras_internal_14(uuid) from public,anon,authenticated;
create function public.restaurant_extras(rid uuid) returns jsonb language sql stable security definer set search_path='' as $$
 with result as (select public.extras_internal_14(rid) d)
 select jsonb_set(d,'{posts}',coalesce((select jsonb_agg(p - array['submitter_gender','purpose_other','id','created_at']) from jsonb_array_elements(d->'posts') p),'[]'))
 ||jsonb_build_object('photos',coalesce((select to_jsonb(r.photo_paths) from public.restaurants r where r.id=rid and r.is_published),'[]'))
 from result
$$;
revoke all on function public.restaurant_extras(uuid) from public;
grant execute on function public.restaurant_extras(uuid) to anon,authenticated;

update storage.buckets set public=false where id='restaurant-photos';
create or replace function public.can_read_restaurant_photo(object_name text) returns boolean language sql stable security definer set search_path='' as $$
 select public.is_admin() or exists(
 select 1 from public.restaurants r where r.is_published and
 (object_name=any(r.photo_paths) or exists(select 1 from public.recommendation_votes v where v.restaurant_id=r.id and v.is_visible and v.payload->'photo_paths' ? object_name)))
$$;
alter policy restaurant_photo_read on storage.objects using (
 bucket_id='restaurant-photos' and storage.allow_only_operation('storage.object.get_authenticated')
 and public.can_read_restaurant_photo(name));

create table public.meshi_reports(
 id uuid primary key default gen_random_uuid(), shop uuid references public.restaurants(id),
 reporter uuid not null references auth.users(id), reason text not null check(reason in ('閉店・移転','メニュー・値段','地図・住所','駐輪','写真・個人情報','掲載の取り下げ','その他')),
 body text not null check(length(body) between 1 and 500), created_at timestamptz not null default now(), resolved_at timestamptz);
create index reports_limit on public.meshi_reports(reporter,created_at);
alter table public.meshi_reports enable row level security;
revoke all on public.meshi_reports from public,anon,authenticated;
grant select(id,shop,reason,body,created_at,resolved_at) on public.meshi_reports to authenticated;
create policy reports_admin on public.meshi_reports for select to authenticated using(public.is_admin());
insert into public.line_notification_sources values('meshi_reports','めしマップ・報告','https://syu-syuto.github.io/gakugei-meshi-map/#admin',true);
create function public.report_meshi(rid uuid,category text,detail text) returns void language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); eid uuid;
begin
 if uid is null or (rid is not null and not exists(select 1 from public.restaurants where id=rid and is_published)) then raise exception '店舗の掲載状況を確認してください'; end if;
 if coalesce(detail,'') !~ '[^[:space:]　]' or length(detail)>500 then raise exception '内容を500文字以内で入力してください'; end if;
 perform pg_advisory_xact_lock(hashtextextended(uid::text,14));
 if (select count(*) from public.meshi_reports where reporter=uid and created_at>now()-interval '24 hours')>=10 then raise exception '報告は24時間で10件までです'; end if;
 if exists(select 1 from public.meshi_reports where reporter=uid and shop is not distinct from rid and reason=category and created_at>now()-interval '10 minutes') then raise exception '同じ内容の報告は10分後にお願いします'; end if;
 insert into public.meshi_reports(shop,reporter,reason,body) values(rid,uid,category,trim(detail)) returning id into eid;
 perform public.enqueue_line_notification('meshi_reports',eid::text,'管理画面に新しい報告があります','other');
end $$;
create function public.resolve_meshi(report_id uuid) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.is_admin() then raise exception '管理者専用です'; end if;
 update public.meshi_reports set resolved_at=now() where id=report_id and resolved_at is null;
 update public.line_notification_events set dismissed=true where source_key='meshi_reports' and event_key=report_id::text;
end $$;
revoke all on function public.report_meshi(uuid,text,text),public.resolve_meshi(uuid) from public,anon;
grant execute on function public.report_meshi(uuid,text,text),public.resolve_meshi(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
