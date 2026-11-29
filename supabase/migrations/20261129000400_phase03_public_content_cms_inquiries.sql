-- Phase 03 public content, CMS and enterprise inquiry intake.
-- Applies only to the repository's disposable/local migration workflow unless separately authorized.
begin;

create table if not exists public.public_content (
  id uuid primary key default gen_random_uuid(),
  content_type text not null check (content_type in ('landing_section','faq','resource')),
  slug text not null check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) between 2 and 120),
  locale text not null check (locale in ('id','en')),
  title text not null check (length(trim(title)) between 2 and 180),
  summary text check (summary is null or length(summary) <= 500),
  body text not null check (length(trim(body)) between 1 and 30000),
  seo_title text check (seo_title is null or length(seo_title) <= 70),
  seo_description text check (seo_description is null or length(seo_description) <= 180),
  featured_image_url text check (featured_image_url is null or featured_image_url ~ '^https?://'),
  sort_order integer not null default 0 check (sort_order between -10000 and 10000),
  status text not null default 'draft' check (status in ('draft','published','scheduled','archived')),
  publish_at timestamptz,
  published_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(content_type,slug,locale),
  check ((status <> 'scheduled') or publish_at is not null),
  check ((status <> 'published') or published_at is not null)
);
create index if not exists public_content_public_order_idx
  on public.public_content(content_type,locale,sort_order, published_at desc)
  where status='published';
create index if not exists public_content_schedule_idx
  on public.public_content(publish_at)
  where status='scheduled';

create table if not exists public.enterprise_inquiries (
  id uuid primary key default gen_random_uuid(),
  company_name text not null check (length(trim(company_name)) between 2 and 180),
  country text not null check (length(trim(country)) between 2 and 80),
  company_website text check (company_website is null or length(company_website) <= 500),
  business_email text not null check (length(business_email) <= 254),
  contact_person text not null check (length(trim(contact_person)) between 2 and 160),
  contact_phone text not null check (length(contact_phone) between 8 and 40),
  domain_category text not null check (length(trim(domain_category)) between 2 and 120),
  estimated_volume text not null check (length(trim(estimated_volume)) between 2 and 80),
  delivery_format text check (delivery_format is null or length(delivery_format) <= 120),
  target_deadline text check (target_deadline is null or length(target_deadline) <= 120),
  requirement_summary text not null check (length(trim(requirement_summary)) between 20 and 5000),
  consent_to_contact boolean not null check (consent_to_contact=true),
  locale text not null check (locale in ('id','en')),
  source text not null default 'corporate_website' check (source in ('corporate_website','enterprise_partnership')),
  status text not null default 'submitted'
    check (status in ('submitted','reviewing','contacted','qualified','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists enterprise_inquiries_status_created_idx
  on public.enterprise_inquiries(status,created_at desc);

-- Fixed-window abuse controls use an HMAC of normalized business email; raw email is never stored.
create table if not exists public.public_inquiry_rate_limits (
  key_hash text not null check (key_hash ~ '^[a-f0-9]{64}$'),
  window_started_at timestamptz not null,
  hit_count integer not null check (hit_count > 0),
  primary key(key_hash,window_started_at)
);
create index if not exists public_inquiry_rate_limits_window_idx
  on public.public_inquiry_rate_limits(window_started_at);

create table if not exists public.content_audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references public.profiles(id) on delete set null,
  action text not null check (action in (
    'content.created','content.updated','content.published','content.scheduled',
    'content.archived','content.auto_published','content.media_uploaded','inquiry.submitted','inquiry.status_updated'
  )),
  target_type text not null check (target_type in ('public_content','enterprise_inquiry')),
  target_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  request_id text default nullif(current_setting('egvox.request_id',true),''),
  created_at timestamptz not null default now()
);
create index if not exists content_audit_target_idx
  on public.content_audit_events(target_type,target_id,created_at desc);
create index if not exists content_audit_actor_idx
  on public.content_audit_events(actor_user_id,created_at desc);

insert into public.permissions(id,description) values
  ('content.read','Read CMS content and content audit metadata'),
  ('content.create','Create CMS content drafts'),
  ('content.update','Edit CMS content drafts'),
  ('content.publish','Publish or schedule CMS content'),
  ('content.archive','Archive CMS content'),
  ('content.media.upload','Upload sanitized CMS featured images through backend Storage'),
  ('enterprise.inquiry.read','Read private enterprise partnership inquiries'),
  ('enterprise.inquiry.update','Update enterprise inquiry status')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
  select 'super_admin',id from public.permissions
  where id in ('content.read','content.create','content.update','content.publish',
    'content.archive','content.media.upload','enterprise.inquiry.read','enterprise.inquiry.update')
on conflict do nothing;

-- Publicly readable, backend-upload-only CMS media. The service key never reaches browsers.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('egvox-public-content','egvox-public-content',true,4194304,
  array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set
  public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

-- Even if a broader Storage policy is added later, browser roles cannot write this bucket.
drop policy if exists egvox_public_content_no_browser_insert on storage.objects;
create policy egvox_public_content_no_browser_insert on storage.objects
  as restrictive for insert to anon,authenticated
  with check (bucket_id <> 'egvox-public-content');
drop policy if exists egvox_public_content_no_browser_update on storage.objects;
create policy egvox_public_content_no_browser_update on storage.objects
  as restrictive for update to anon,authenticated
  using (bucket_id <> 'egvox-public-content')
  with check (bucket_id <> 'egvox-public-content');
drop policy if exists egvox_public_content_no_browser_delete on storage.objects;
create policy egvox_public_content_no_browser_delete on storage.objects
  as restrictive for delete to anon,authenticated
  using (bucket_id <> 'egvox-public-content');

alter table public.public_content enable row level security;
alter table public.enterprise_inquiries enable row level security;
alter table public.public_inquiry_rate_limits enable row level security;
alter table public.content_audit_events enable row level security;

drop policy if exists public_content_api_read on public.public_content;
create policy public_content_api_read on public.public_content
  for select to egvox_api
  using (
    ((status='published' and published_at is not null and published_at<=now())
    or (status='scheduled' and publish_at is not null and publish_at<=now()))
    or public.has_permission('content.read',null)
  );
drop policy if exists public_content_admin_insert on public.public_content;
create policy public_content_admin_insert on public.public_content
  for insert to egvox_api
  with check (public.has_permission('content.create',null));
drop policy if exists public_content_admin_update on public.public_content;
create policy public_content_admin_update on public.public_content
  for update to egvox_api
  using (
    public.has_permission('content.update',null)
    or public.has_permission('content.publish',null)
    or public.has_permission('content.archive',null)
  )
  with check (
    public.has_permission('content.update',null)
    or public.has_permission('content.publish',null)
    or public.has_permission('content.archive',null)
  );
-- Scheduled publication is a narrowly-scoped backend transition, not a browser capability.
drop policy if exists public_content_due_publish on public.public_content;
create policy public_content_due_publish on public.public_content
  for update to egvox_api
  using (status='scheduled' and publish_at is not null and publish_at<=now())
  with check (status='published' and published_at is not null);

drop policy if exists enterprise_inquiries_backend_insert on public.enterprise_inquiries;
create policy enterprise_inquiries_backend_insert on public.enterprise_inquiries
  for insert to egvox_api with check (consent_to_contact=true);
drop policy if exists enterprise_inquiries_admin_read on public.enterprise_inquiries;
create policy enterprise_inquiries_admin_read on public.enterprise_inquiries
  for select to egvox_api using (public.has_permission('enterprise.inquiry.read',null));
drop policy if exists enterprise_inquiries_admin_update on public.enterprise_inquiries;
create policy enterprise_inquiries_admin_update on public.enterprise_inquiries
  for update to egvox_api
  using (public.has_permission('enterprise.inquiry.update',null))
  with check (public.has_permission('enterprise.inquiry.update',null));

drop policy if exists public_inquiry_rate_limits_backend_all on public.public_inquiry_rate_limits;
create policy public_inquiry_rate_limits_backend_all on public.public_inquiry_rate_limits
  for all to egvox_api using (true) with check (true);
drop policy if exists content_audit_backend_all on public.content_audit_events;
create policy content_audit_backend_all on public.content_audit_events
  for all to egvox_api using (true) with check (true);

revoke all on public.public_content,public.enterprise_inquiries,
  public.public_inquiry_rate_limits,public.content_audit_events from public,anon,authenticated;
grant select,insert,update on public.public_content to egvox_api;
grant select,insert,update on public.enterprise_inquiries to egvox_api;
grant select,insert,update,delete on public.public_inquiry_rate_limits to egvox_api;
grant select,insert on public.content_audit_events to egvox_api;
grant usage,select on sequence public.content_audit_events_id_seq to egvox_api;

-- Initial CMS-managed editorial content; no synthetic project, freelancer or vendor records.
insert into public.public_content
  (content_type,slug,locale,title,summary,body,seo_title,seo_description,sort_order,status,published_at)
values
('landing_section','public-introduction','id','Jaringan Data Pengalaman Manusia',
 'EgvoX menghubungkan kebutuhan pengumpulan video egocentric, anotasi manusia, dan tata kelola data.',
 'EgvoX adalah platform marketplace dan managed data operations untuk membantu organisasi merencanakan pengumpulan video egocentric, proses anotasi manusia, pemeriksaan kualitas, dan pengiriman dataset sesuai ruang lingkup kerja sama.',
 'Tentang EgvoX','Platform pengumpulan video egocentric dan managed data operations.',10,'published',now()),
('landing_section','public-introduction','en','The Human Experience Data Network',
 'EgvoX connects egocentric video collection, human annotation and managed data operations needs.',
 'EgvoX is a marketplace and managed data operations platform designed to help organizations scope egocentric video collection, human annotation, quality review and dataset delivery under an agreed project scope.',
 'About EgvoX','Egocentric video collection and managed data operations platform.',10,'published',now()),
('faq','enterprise-contract','id','Bagaimana kerja sama Enterprise dilakukan?',
 'Enterprise mengajukan kebutuhan kepada tim Partnership EgvoX.',
 'Form partnership mencatat permintaan awal untuk ditinjau dan ditindaklanjuti. Pengiriman formulir bukan kontrak, persetujuan harga, atau pemesanan otomatis.',
 'FAQ Kerja Sama Enterprise','Penjelasan alur permintaan partnership Enterprise EgvoX.',10,'published',now()),
('faq','enterprise-contract','en','How does Enterprise partnership work?',
 'Enterprise submits its requirements to the EgvoX Partnership team.',
 'The partnership form records an initial inquiry for review and follow-up. Submission is not a contract, price approval or automatic order.',
 'Enterprise Partnership FAQ','How EgvoX Enterprise partnership inquiries work.',10,'published',now()),
('faq','public-data','id','Apakah video mentah ditampilkan secara publik?',
 'Tidak. Materi mentah tidak menjadi konten katalog publik.',
 'Informasi publik harus dibatasi pada konten editorial dan preview yang secara khusus telah disetujui untuk publikasi. Video mentah dan materi produksi tidak ditampilkan sebagai listing publik.',
 'FAQ Privasi Data','Kebijakan preview publik dan penanganan video mentah EgvoX.',20,'published',now()),
('faq','public-data','en','Is raw video displayed publicly?',
 'No. Raw production media is not public catalog content.',
 'Public information is limited to editorial content and previews specifically approved for publication. Raw footage and production materials are not exposed as public listings.',
 'Data Privacy FAQ','EgvoX public preview and raw footage handling principles.',20,'published',now()),
('resource','enterprise-inquiry-guide','id','Panduan Permintaan Kemitraan',
 'Informasi yang membantu tim EgvoX memahami kebutuhan data Anda.',
 'Siapkan kategori domain, estimasi volume, format delivery, target waktu, dan ringkasan kebutuhan. Tim akan menggunakan informasi ini untuk meninjau permintaan awal.',
 'Panduan Partnership EgvoX','Informasi yang perlu disiapkan sebelum mengajukan kemitraan EgvoX.',10,'published',now()),
('resource','enterprise-inquiry-guide','en','Enterprise Partnership Request Guide',
 'Information that helps EgvoX understand your data requirements.',
 'Prepare your domain category, estimated volume, delivery format, target timeline and a concise requirement summary. The team uses this information to review the initial inquiry.',
 'EgvoX Partnership Guide','What to prepare before submitting an EgvoX partnership inquiry.',10,'published',now())
on conflict(content_type,slug,locale) do nothing;

commit;
