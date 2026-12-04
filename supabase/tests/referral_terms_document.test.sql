-- Referral program terms as a legal document kind (migration 20261224000200).
begin;
select plan(2);
insert into auth.users(id,email) values ('29100000-0000-0000-0000-000000000001','terms@legal.test');
select lives_ok($$insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
  select 'referral_terms','ZZ','en','2099-01-01','Referral terms test',repeat('Referral terms body text. ',5),id from public.profiles where id='29100000-0000-0000-0000-000000000001'$$,
  'referral_terms is an accepted legal document kind');
select throws_ok($$insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
  select 'referral_bonus','ZZ','en','2099-01-02','Unknown kind',repeat('Unknown kind body text. ',5),id from public.profiles where id='29100000-0000-0000-0000-000000000001'$$,
  '23514',null,'Unknown legal document kinds are refused');
select * from finish();
rollback;
