-- Phase 17 finance: credit notes and refunds of paid enterprise invoices with compensating ledger entries (provider and bank
-- transfer), production funding protection, revenue reversal, and offline bank-transfer settlement under dual control.
-- Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(34);

select ok((select count(*)=3 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('enterprise_bank_settlements','enterprise_credit_notes','enterprise_credit_note_sequences')),'Phase 17 finance tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.enterprise_credit_notes','SELECT') and not has_table_privilege('anon','public.enterprise_bank_settlements','SELECT')
  and not has_table_privilege('egvox_api','public.enterprise_credit_notes','INSERT') and not has_table_privilege('egvox_api','public.enterprise_bank_settlements','UPDATE')
  and not has_table_privilege('egvox_api','public.enterprise_credit_note_sequences','SELECT'),'Finance records are written only through audited functions');
select ok(has_function_privilege('egvox_payments','public.enterprise_credit_note_refund_result(uuid,boolean,text,text)','EXECUTE')
  and not has_function_privilege('egvox_api','public.enterprise_credit_note_refund_result(uuid,boolean,text,text)','EXECUTE')
  and not has_function_privilege('authenticated','public.enterprise_bank_settlement_decide(uuid,text,text)','EXECUTE')
  and not has_function_privilege('egvox_api','public.credit_note_complete(uuid,boolean,text)','EXECUTE')
  and not has_function_privilege('anon','public.enterprise_credit_note_issue(uuid,bigint,text,text)','EXECUTE'),'Provider refund results are webhook-only; helpers are server-only');


-- Signed contract chain (Phase 14 guards apply).
insert into auth.users(id,email) values('16000000-0000-0000-0000-00000000000a','sales@p16.test'),('16000000-0000-0000-0000-00000000000e','owner@p16.test'),
 ('16000000-0000-0000-0000-00000000000b','pm@p16.test'),('16000000-0000-0000-0000-00000000000c','free@p16.test'),('16000000-0000-0000-0000-00000000000d','nolisting@p16.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('16000000-0000-0000-0000-00000000000a','platform_sales_partnership',null,'active'),
 ('16000000-0000-0000-0000-00000000000b','platform_project_manager',null,'active'),('16000000-0000-0000-0000-00000000000c','freelancer_contributor',null,'active'),
 ('16000000-0000-0000-0000-00000000000d','freelancer_contributor',null,'active');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,created_by) values('16000000-0000-0000-0000-0000000000e1','enterprise','P15 Robotics','SG','R16-1','o@p16.test',
  'robotics','c','r','p',now(),'v1','approved','16000000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('16000000-0000-0000-0000-0000000000e1','16000000-0000-0000-0000-00000000000e','enterprise_owner','active','16000000-0000-0000-0000-00000000000e');
insert into public.enterprise_requests(id,code,organization_id,source,company_legal_name,country_code,business_email,contact_person,use_case,created_by)
 values('16000000-0000-0000-0000-0000000000a1','ER-20261205-00000001','16000000-0000-0000-0000-0000000000e1','enterprise_workspace','P15 Robotics','SG','o@p16.test',
 'Owner','Egocentric kitchen footage for manipulation research.','16000000-0000-0000-0000-00000000000e');
update public.enterprise_requests set status='qualification' where id='16000000-0000-0000-0000-0000000000a1';
update public.enterprise_requests set status='discovery' where id='16000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_requirement_versions(id,request_id,version,specification,specification_sha256,created_by,confirmed_by,confirmed_at) values
 ('16000000-0000-0000-0000-0000000000b1','16000000-0000-0000-0000-0000000000a1',1,'{"video_hours":100}',repeat('a',64),'16000000-0000-0000-0000-00000000000a',
  '16000000-0000-0000-0000-00000000000e',now());
update public.enterprise_requests set status='requirements_defined' where id='16000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_proposals(id,request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('16000000-0000-0000-0000-0000000000c1','16000000-0000-0000-0000-0000000000a1',1,
  '16000000-0000-0000-0000-0000000000b1','Proposal','Collection of 100 hours of kitchen footage with QA.','["100h"]','USD',
  '[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":2000000}]',2000000,2000000,
  '[{"title":"Kick-off","amount_minor":1000000},{"title":"Delivery","amount_minor":1000000}]','{}','{}',current_date+30,'16000000-0000-0000-0000-00000000000a');
update public.enterprise_requests set status='proposal_draft' where id='16000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='sent',sent_by='16000000-0000-0000-0000-00000000000a',sent_at=now() where id='16000000-0000-0000-0000-0000000000c1';
update public.enterprise_requests set status='proposal_sent' where id='16000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='accepted',decided_by='16000000-0000-0000-0000-00000000000e',decided_at=now() where id='16000000-0000-0000-0000-0000000000c1';
update public.enterprise_requests set status='contract_pending' where id='16000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_contracts(id,contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,terms,sla_terms,commercial_terms,created_by)
 values('16000000-0000-0000-0000-0000000000d1','EC-20261205-00000001','16000000-0000-0000-0000-0000000000a1','16000000-0000-0000-0000-0000000000e1',
 '16000000-0000-0000-0000-0000000000c1','16000000-0000-0000-0000-0000000000b1','USD',2000000,'{"scope":"x"}','{}','{}','16000000-0000-0000-0000-00000000000a');
update public.enterprise_contracts set status='pending_signature',terms_sha256=repeat('f',64) where id='16000000-0000-0000-0000-0000000000d1';
update public.enterprise_contracts set enterprise_signed_by='16000000-0000-0000-0000-00000000000e',enterprise_signer_name='Owner',enterprise_signer_title='CEO',enterprise_signed_at=now(),
 platform_signed_by='16000000-0000-0000-0000-00000000000a',platform_signer_name='Sales Lead',platform_signer_title='Head of Partnerships',platform_signed_at=now(),status='signed'
 where id='16000000-0000-0000-0000-0000000000d1';
insert into public.official_projects(id,code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('16000000-0000-0000-0000-0000000000f1','OP-20261205-00000001','16000000-0000-0000-0000-0000000000d1',
  '16000000-0000-0000-0000-0000000000a1','16000000-0000-0000-0000-0000000000e1','16000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),
  'Kitchen dataset','USD',2000000,'16000000-0000-0000-0000-00000000000b','16000000-0000-0000-0000-00000000000b');

-- Milestones, work package, eligible freelancer with an accepted allocation.
insert into public.official_project_milestones(id,project_id,sequence,title,amount_minor) values('16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-0000000000f1',1,'Kick-off',1000000),('16000000-0000-0000-0000-000000000042','16000000-0000-0000-0000-0000000000f1',2,'Delivery',1000000);
insert into auth.users(id,email) values('16000000-0000-0000-0000-000000000091','ops-owner@p17f.test'),('16000000-0000-0000-0000-000000000092','fin-a@p17f.test'),
 ('16000000-0000-0000-0000-000000000093','fin-b@p17f.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('16000000-0000-0000-0000-000000000092','finance_operator',null,'active'),
 ('16000000-0000-0000-0000-000000000093','finance_operator',null,'active');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('16000000-0000-0000-0000-000000000081','vendor','EgvoX Operations P17F','SG','R17-OPS','ops@p17f.test','data','c','r','p',now(),'v1','approved',true,'16000000-0000-0000-0000-000000000091');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values('16000000-0000-0000-0000-000000000081','16000000-0000-0000-0000-000000000091','vendor_owner','active','16000000-0000-0000-0000-000000000091');
insert into public.billing_profiles(organization_id,region,country_code,created_by) values('16000000-0000-0000-0000-000000000081','international','SG','16000000-0000-0000-0000-000000000091'),('16000000-0000-0000-0000-0000000000e1','international','SG','16000000-0000-0000-0000-00000000000e');
insert into public.official_operating_organizations(organization_id,currency,reason,designated_by) values('16000000-0000-0000-0000-000000000081','USD','EgvoX operating entity','16000000-0000-0000-0000-000000000091');
update public.official_projects set operating_organization_id='16000000-0000-0000-0000-000000000081',cost_plan='[{"label":"Contributors","amount_minor":1500000}]',planned_cost_minor=1500000 where id='16000000-0000-0000-0000-0000000000f1';
insert into public.enterprise_invoices(id,number,project_id,milestone_id,organization_id,region,currency,subtotal_minor,total_minor,lines,due_date,issued_by) values
 ('16000000-0000-0000-0000-000000000061','EI-INT-2026-910001','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-0000000000e1','international','USD',1000000,1000000,'[{"description":"Kick-off","amount_minor":1000000}]',current_date+14,'16000000-0000-0000-0000-00000000000b'),
 ('16000000-0000-0000-0000-000000000062','EI-INT-2026-910002','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000042','16000000-0000-0000-0000-0000000000e1','international','USD',1000000,1000000,'[{"description":"Delivery","amount_minor":1000000}]',current_date+30,'16000000-0000-0000-0000-00000000000b');
insert into public.payment_orders(id,organization_id,region,provider,currency,amount_minor,purpose,enterprise_invoice_id,provider_order_id,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-000000000071','16000000-0000-0000-0000-0000000000e1','international','stripe','USD',1000000,'enterprise_invoice','16000000-0000-0000-0000-000000000061','EGX-INT-P17FINV001',repeat('3',64),'16000000-0000-0000-0000-00000000000e');
update public.payment_orders set status='settled',settled_at=now(),provider_payment_ref='pi_p17f' where id='16000000-0000-0000-0000-000000000071';
select is(public.settle_enterprise_invoice('16000000-0000-0000-0000-000000000071'),'paid','Fixture invoice is provider-settled');
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.bal(o text,a text) returns bigint language sql as $$
 select coalesce((select balance_minor from public.ledger_account_balances where owner_id is not distinct from o::uuid and account_type=a and currency='USD'),0) $$;
create temp table p17f(k text primary key, v text);

-- Credit notes on a provider-paid invoice.
select pg_temp.as_user('16000000-0000-0000-0000-00000000000b');
select throws_ok($$select public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',100000,'Scope reduced by agreement',repeat('a',64))$$,'42501',null,
  'Only finance can issue credit notes');
select pg_temp.as_user('16000000-0000-0000-0000-000000000092');
select throws_ok($$select public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000062',100000,'Scope reduced by agreement',repeat('a',64))$$,'23514',null,
  'Unpaid invoices are voided, not credited');
insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','funding','USD',700000,repeat('6',64),'16000000-0000-0000-0000-000000000092');
select throws_ok($$select public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',400000,'Scope reduced by agreement',repeat('a',64))$$,'23514',null,
  'Amounts drawn into production cannot be credited until released');
select throws_ok($$select public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',100000,'short',repeat('a',64))$$,'23514',null,'A credit note needs a reason');
insert into p17f select 'cn1',public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',200000,'Scope reduced by agreement',repeat('a',64))::text;
select ok((select (v::jsonb->>'refund_method')='provider' and (v::jsonb->>'number') ~ '^CN-INT-' and (v::jsonb->>'refund_id') is not null from p17f where k='cn1'),
  'A provider-paid invoice is refunded through the provider');
select ok((select (public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',200000,'Scope reduced by agreement',repeat('a',64))->>'replayed')::boolean),
  'Credit note issue is idempotent by key');
select throws_ok($$select public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',300000,'Scope reduced by agreement',repeat('a',64))$$,'23505',null,
  'An idempotency key cannot be reused for a different amount');
select ok(pg_temp.bal('16000000-0000-0000-0000-0000000000e1','enterprise_prepaid')=100000 and pg_temp.bal('16000000-0000-0000-0000-0000000000e1','refund_pending')=200000,
  'Issuing moves enterprise prepaid funds to refund pending (compensating posting)');
select throws_ok($$select public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',200000,'Second credit for the same scope',repeat('b',64))$$,'23514',null,
  'Credits never exceed the settled amount less funding and earlier credits');
select throws_ok($$update public.enterprise_credit_notes set amount_minor=1$$,'55000',null,'Credit notes are immutable');
select throws_ok($$insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','funding','USD',200000,repeat('7',64),'16000000-0000-0000-0000-000000000092')$$,
  '23514',null,'Credited money can no longer fund production');
reset role;
select is(public.enterprise_credit_note_refund_result((select (v::jsonb->>'refund_id')::uuid from p17f where k='cn1'),true,'re_p17f',null),'credit_note_refunded',
  'A verified provider refund completes the credit note');
select is(public.enterprise_credit_note_refund_result((select (v::jsonb->>'refund_id')::uuid from p17f where k='cn1'),true,'re_p17f',null),'ignored','Refund results are idempotent');
select ok(pg_temp.bal('16000000-0000-0000-0000-0000000000e1','refund_pending')=0 and pg_temp.bal(null,'provider_clearing')=800000
  and (select status from public.payment_orders where id='16000000-0000-0000-0000-000000000071')='partially_refunded','Provider refund clears refund pending and provider clearing');

-- Failed provider refund after milestone recognition: revenue reversal and compensating reversal.
insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,reason,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','release','USD',300000,'Return unused funding',repeat('8',64),'16000000-0000-0000-0000-000000000092');
select pg_temp.as_user('16000000-0000-0000-0000-000000000092');
insert into p17f select 'cn2',public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000061',400000,'Partial service credit for delay',repeat('c',64))::text;
select ok(pg_temp.bal('16000000-0000-0000-0000-0000000000e1','enterprise_prepaid')=0 and (select (v::jsonb->>'revenue_reversed_minor')::bigint=0 from p17f where k='cn2'),
  'Unallocated prepaid funds are credited before any revenue');
reset role;
select is(public.enterprise_credit_note_refund_result((select (v::jsonb->>'refund_id')::uuid from p17f where k='cn2'),false,null,'card_expired'),'credit_note_failed',
  'A failed provider refund fails the credit note');
select ok(pg_temp.bal('16000000-0000-0000-0000-0000000000e1','enterprise_prepaid')=400000 and pg_temp.bal('16000000-0000-0000-0000-0000000000e1','refund_pending')=0
  and (select status='failed' and failure_reason='card_expired' from public.enterprise_credit_notes where id=(select (v::jsonb->>'id')::uuid from p17f where k='cn2')),
  'Failure is reversed by a compensating posting back to enterprise prepaid funds');
select ok((select count(*)=0 from public.ledger_transactions t where t.reference_type='credit_note' and exists(select 1 from public.ledger_entries e where e.transaction_id=t.id)
  and t.kind not in ('credit_note_issued','credit_note_refunded','credit_note_reversal')),'Credit note postings use dedicated ledger kinds');

-- Offline bank-transfer settlement with dual control.
select pg_temp.as_user('16000000-0000-0000-0000-00000000000e');
select throws_ok($$select public.enterprise_bank_settlement_record('16000000-0000-0000-0000-000000000062',1000000,'BCA-20261201-0001',current_date,repeat('d',64),'')$$,'42501',null,
  'Enterprises cannot record bank settlements');
select pg_temp.as_user('16000000-0000-0000-0000-000000000092');
select throws_ok($$select public.enterprise_bank_settlement_record('16000000-0000-0000-0000-000000000062',999900,'BCA-20261201-0001',current_date,repeat('d',64),'')$$,'23514',null,
  'The transfer must equal the invoice total');
select throws_ok($$select public.enterprise_bank_settlement_record('16000000-0000-0000-0000-000000000061',1000000,'BCA-20261201-0001',current_date,repeat('d',64),'')$$,'23514',null,
  'Paid invoices cannot be settled again');
insert into p17f select 'bs',public.enterprise_bank_settlement_record('16000000-0000-0000-0000-000000000062',1000000,'BCA-20261201-0001',current_date,repeat('d',64),'Statement line 14')::text;
select throws_ok($$insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,purpose,enterprise_invoice_id,provider_order_id,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000e1','international','stripe','USD',1000000,'enterprise_invoice','16000000-0000-0000-0000-000000000062','EGX-INT-P17FINV002',repeat('4',64),'16000000-0000-0000-0000-00000000000e')$$,
  '23514',null,'No provider checkout while a bank transfer is being verified');
select throws_ok($$select public.enterprise_bank_settlement_decide((select v::uuid from p17f where k='bs'),'approved',null)$$,'42501',null,
  'Dual control: the recorder cannot approve');
select pg_temp.as_user('16000000-0000-0000-0000-000000000093');
select ok((public.enterprise_bank_settlement_decide((select v::uuid from p17f where k='bs'),'approved',null)->>'status')='approved','A second finance operator approves');
select ok((select status='paid' and bank_settlement_id=(select v::uuid from p17f where k='bs') and payment_order_id is null from public.enterprise_invoices where id='16000000-0000-0000-0000-000000000062')
  and pg_temp.bal(null,'bank_clearing')=1000000 and pg_temp.bal('16000000-0000-0000-0000-0000000000e1','enterprise_prepaid')=1400000,
  'Approval pays the invoice and posts bank clearing to enterprise prepaid funds');
select throws_ok($$select public.enterprise_bank_settlement_decide((select v::uuid from p17f where k='bs'),'rejected','Duplicate of statement line')$$,'23514',null,
  'Decided settlements are final');

-- Bank transfer refund of an offline-settled invoice: issuer cannot confirm.
insert into p17f select 'cn3',public.enterprise_credit_note_issue('16000000-0000-0000-0000-000000000062',300000,'Unused capacity credited back',repeat('e',64))::text;
select ok((select (v::jsonb->>'refund_method')='bank_transfer' and (v::jsonb->>'refund_id') is null from p17f where k='cn3'),'Offline-settled invoices are refunded by bank transfer');
select throws_ok($$select public.enterprise_credit_note_bank_refund((select (v::jsonb->>'id')::uuid from p17f where k='cn3'),'confirm','BCA-OUT-0001',repeat('f',64),null)$$,'42501',null,
  'Dual control: the issuer cannot confirm the bank refund');
select pg_temp.as_user('16000000-0000-0000-0000-000000000092');
select is(public.enterprise_credit_note_bank_refund((select (v::jsonb->>'id')::uuid from p17f where k='cn3'),'confirm','BCA-OUT-0001',repeat('f',64),null),'refunded',
  'A different finance operator confirms the bank refund');
select ok(pg_temp.bal(null,'bank_clearing')=700000
  and (public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1')->>'balanced')::boolean
  and (public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1')->>'credited_minor')::bigint=500000
  and (public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1')->>'ledger_settled_minor')::bigint=2000000,
  'Reconciliation balances provider and bank settlements, credits and funding');

select * from finish();
rollback;
