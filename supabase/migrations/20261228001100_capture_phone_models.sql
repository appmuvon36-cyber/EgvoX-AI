-- EgvoX Capture FR-C-07: the phones that staff list for Capture. Advice only: nothing refuses a phone because of this table, and no phone is seeded here.
begin;

create table if not exists public.capture_phone_models (
 id uuid primary key default gen_random_uuid(),
 platform text not null check(platform in ('android','ios')),
 brand text not null check(length(brand) between 1 and 60),
 name text not null check(length(name) between 1 and 120),
 recommendation text not null check(recommendation in ('recommended','known')),
 camera_note jsonb check(camera_note is null or jsonb_typeof(camera_note)='object'),
 -- iOS: the whole reported model. Android: Build.MODEL without the manufacturer.
 identifiers text[] not null check(cardinality(identifiers) between 1 and 100),
 source_url text check(source_url ~ '^https://' and length(source_url)<=500),
 test_report text check(length(test_report) between 3 and 200),
 status text not null check(status in ('draft','active','retired')),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(recommendation='known' or source_url is not null)
);
create index if not exists capture_phone_models_created_idx on public.capture_phone_models(created_at desc,id desc);
create index if not exists capture_phone_models_active_idx on public.capture_phone_models(platform,brand,name) where status='active';

-- What the app shows of an entry.
create or replace function public.capture_phone_model_json(m public.capture_phone_models) returns jsonb language sql immutable set search_path=pg_catalog,public as $$
 select jsonb_build_object('id',m.id,'platform',m.platform,'brand',m.brand,'name',m.name,'recommendation',m.recommendation,'camera_note',m.camera_note,
  'verification',case when m.test_report is null then 'published_specification' else 'team_tested' end)
$$;

-- The active entry of a reported model, or null. The longest code wins. A code is compared as text, never as a pattern.
create or replace function public.capture_phone_model(p_platform text,p_model text) returns jsonb
language sql stable set search_path=pg_catalog,public as $$
 select public.capture_phone_model_json(m) from public.capture_phone_models m cross join lateral unnest(m.identifiers) as i(code)
  where m.status='active' and m.platform=p_platform and (lower(btrim(p_model))=lower(i.code)
   or (p_platform='android' and right(lower(btrim(p_model)),length(i.code)+1)=' '||lower(i.code)))
  order by length(i.code) desc,m.id limit 1
$$;

-- Outcome: ok, not_found, platform_fixed or taken (p.identifiers that another active entry of the platform has).
create or replace function public.save_capture_phone_model(p_id uuid,p jsonb,p_create boolean,out outcome text,out taken text[])
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_old public.capture_phone_models; v_codes text[] := array(select jsonb_array_elements_text(p->'identifiers'));
begin
 perform public.capture_require_staff('capture.device.manage');
 perform pg_advisory_xact_lock(hashtextextended('capture_phone_models',0));
 select * into v_old from public.capture_phone_models m where m.id=p_id for update;
 if not p_create and v_old.id is null then outcome:='not_found'; return; end if;
 if not p_create and v_old.platform<>p->>'platform' then outcome:='platform_fixed'; return; end if;
 if p->>'status'='active' then
   select array_agg(c.code order by c.code) into taken from unnest(v_codes) as c(code) where exists(select 1 from public.capture_phone_models m, unnest(m.identifiers) as i(code)
     where m.status='active' and m.platform=p->>'platform' and m.id<>p_id and lower(i.code)=lower(c.code));
   if taken is not null then outcome:='taken'; return; end if;
 end if;
 insert into public.capture_phone_models as m(id,platform,brand,name,recommendation,camera_note,identifiers,source_url,test_report,status,created_by)
  values(p_id,p->>'platform',p->>'brand',p->>'name',p->>'recommendation',nullif(p->'camera_note','null'),v_codes,p->>'source_url',p->>'test_report',p->>'status',auth.uid())
  on conflict(id) do update set brand=excluded.brand,name=excluded.name,recommendation=excluded.recommendation,camera_note=excluded.camera_note,
   identifiers=excluded.identifiers,source_url=excluded.source_url,test_report=excluded.test_report,status=excluded.status,updated_at=now();
 perform public.capture_audit(case when p_create then 'capture.phone_model_created' else 'capture.phone_model_updated' end,'capture_phone_model',p_id,p-'camera_note');
 outcome:='ok';
end $$;

alter table public.capture_phone_models enable row level security;
drop policy if exists capture_phone_models_read on public.capture_phone_models;
create policy capture_phone_models_read on public.capture_phone_models for select to egvox_api
 using (status='active' or (select public.has_permission('capture.device.manage',null)));
revoke all on public.capture_phone_models from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant select on public.capture_phone_models to egvox_api;
revoke all on function public.capture_phone_model_json(public.capture_phone_models),public.capture_phone_model(text,text),
 public.save_capture_phone_model(uuid,jsonb,boolean) from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant execute on function public.capture_phone_model_json(public.capture_phone_models),public.capture_phone_model(text,text),
 public.save_capture_phone_model(uuid,jsonb,boolean) to egvox_api;

commit;
