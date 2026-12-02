-- Landing page hero copy (owner request, 2026-12-02): professional business positioning and "Data Annotation" wording; EgvoX
-- recruits freelance Data Annotators as well as egocentric video Contributors. Updates only the seeded CMS introduction rows,
-- and only while they still hold the seeded text and were never edited in the CMS, so editor changes are never overwritten.
-- Static editorial copy only (AGENTS.md §4): no counts, ratings, records or claims of activity.
begin;

with changed as (
  update public.public_content c set
    title=v.title, summary=v.summary, body=v.body, seo_title=v.seo_title, seo_description=v.seo_description, updated_at=now()
  from (values
   ('en','The Human Experience Data Network',
    'Production-Grade Egocentric Video Data and Data Annotation for AI & Robotics Teams',
    'EgvoX recruits and manages vetted freelance talent — egocentric video contributors, data annotators and independent QA specialists — to deliver quality-assured, rights-cleared training datasets, from capture brief to accepted delivery.',
    'EgvoX is a marketplace and managed data operations platform for AI and robotics teams. Organizations scope egocentric video collection, data annotation, independent quality assurance and dataset delivery under an agreed project scope, while EgvoX recruits and manages the freelance contributors, data annotators and QA specialists who do the work, with consent, rights and quality controls at every step.',
    'EgvoX — Egocentric Video Data & Data Annotation',
    'Recruit and manage vetted egocentric video contributors, data annotators and QA specialists for quality-assured, rights-cleared AI training datasets.'),
   ('id','Jaringan Data Pengalaman Manusia',
    'Data Video Egocentric dan Data Annotation Berstandar Produksi untuk Tim AI & Robotika',
    'EgvoX merekrut dan mengelola talenta freelance terverifikasi — Contributor video egocentric, Data Annotator, dan QA Specialist independen — untuk menghasilkan dataset pelatihan yang terjamin kualitasnya dan jelas hak penggunaannya, dari brief perekaman hingga dataset diterima.',
    'EgvoX adalah platform marketplace dan managed data operations untuk tim AI dan robotika. Organisasi merencanakan pengumpulan video egocentric, Data Annotation, quality assurance independen, dan pengiriman dataset sesuai ruang lingkup kerja sama, sementara EgvoX merekrut dan mengelola Contributor, Data Annotator, dan QA Specialist freelance yang mengerjakannya, dengan kontrol persetujuan, hak data, dan kualitas di setiap tahap.',
    'EgvoX — Data Video Egocentric & Data Annotation',
    'Rekrut dan kelola Contributor video egocentric, Data Annotator, dan QA Specialist terverifikasi untuk dataset AI yang terjamin kualitas dan haknya.')
  ) v(locale,old_title,title,summary,body,seo_title,seo_description)
  where c.content_type='landing_section' and c.slug='public-introduction' and c.locale=v.locale and c.title=v.old_title and c.updated_by is null
  returning c.id,c.locale
)
insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
select null,'content.updated','public_content',id,jsonb_build_object('source','migration 20261209000100_landing_hero_copy','locale',locale) from changed;

commit;
