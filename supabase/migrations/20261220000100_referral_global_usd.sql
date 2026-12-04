-- Referral program: one global USD program (owner decision 2026-12-04, ADR-0004 revision 1).
-- Atlas Capture runs a single USD referral program for every contributor. The owner chose the same for EgvoX: Indonesian
-- freelancers earn the same USD bonuses as everyone else. Bonuses are credited to the freelancer's USD (international)
-- earnings balance and withdrawn through the USD payout rail (Stripe). Rupiah earnings from work are unchanged.
-- * Every freelancer with a profile belongs to the 'international' referral region, so a referral never crosses currencies.
-- * New programs can only be configured for the 'international' region (USD).
-- No programs, amounts or referrals exist yet in production, so no data is migrated.
begin;

create or replace function public.referral_region_of(p_user uuid) returns text language sql stable security definer set search_path=pg_catalog,public as $$
 select 'international'::text from public.freelancer_profiles fp where fp.user_id=p_user
$$;

create or replace function public.referral_program_region_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if new.region<>'international' then
   raise exception 'referral bonuses are paid in USD under the global program' using errcode='23514';
 end if;
 return new;
end $$;
drop trigger if exists referral_programs_region_guard on public.referral_programs;
create trigger referral_programs_region_guard before insert on public.referral_programs for each row execute function public.referral_program_region_guard();

revoke all on function public.referral_region_of(uuid),public.referral_program_region_guard() from public,anon,authenticated;

commit;
