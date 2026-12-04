'use client';
// Yellow "next steps" warning at the top of the main dashboard. It is driven only by real records from FastAPI:
// - identity: the user's (freelancer) or active organization's (vendor/enterprise) verification case status;
// - catalog profile: the freelancer's service listings, or the vendor's project listings.
// The banner stays while any step is incomplete and disappears by itself once identity is approved and a catalog entry is
// approved/published. When a status cannot be loaded the step says so instead of guessing.
import React, { useEffect, useState } from 'react';
import Link from 'next/link';
import { AlertTriangle, CheckCircle2, Circle, Clock } from 'lucide-react';
import { egvoxApi } from '@/lib/egvox-api';
import type { VerificationCaseDTO } from '@/packages/api-contracts';

type Persona = 'freelancer' | 'vendor' | 'enterprise';
type StepState = 'todo' | 'pending' | 'fix' | 'done' | 'unknown';
type Step = { key: string; title: string; detail: string; state: StepState; href?: string; cta?: string };

const DONE_LISTING = new Set(['approved', 'published']);
const PENDING_LISTING = new Set(['submitted', 'under_review']);

function identityState(cases: VerificationCaseDTO[] | null, subjectType: 'freelancer' | 'organization', subjectId?: string | null): StepState {
  if (!cases) return 'unknown';
  const mine = cases.filter((c) => c.subject_type === subjectType && (!subjectId || c.subject_id === subjectId));
  if (mine.some((c) => c.status === 'approved')) return 'done';
  const latest = mine[0];
  if (!latest || latest.status === 'draft') return 'todo';
  if (latest.status === 'changes_requested' || latest.status === 'rejected') return 'fix';
  return 'pending';
}

function listingState(statuses: string[] | null): StepState {
  if (!statuses) return 'unknown';
  if (statuses.some((s) => DONE_LISTING.has(s))) return 'done';
  if (statuses.some((s) => PENDING_LISTING.has(s))) return 'pending';
  if (statuses.some((s) => s === 'changes_requested' || s === 'rejected')) return 'fix';
  return 'todo';
}

export function GettingStartedBanner({ persona, isId, organizationId, hasName }: { persona: Persona; isId: boolean; organizationId?: string | null; hasName: boolean }) {
  const [cases, setCases] = useState<VerificationCaseDTO[] | null | undefined>(undefined);
  const [listings, setListings] = useState<string[] | null | undefined>(undefined);
  const p = isId ? '/id' : '';

  useEffect(() => {
    let alive = true;
    egvoxApi<{ items: VerificationCaseDTO[] }>('/verification/status').then((r) => { if (alive) setCases(r.items); }).catch(() => { if (alive) setCases(null); });
    const listingUrl = persona === 'freelancer' ? '/freelancer/services' : persona === 'vendor' && organizationId ? '/vendor/projects?organization_id=' + encodeURIComponent(organizationId) + '&limit=100' : null;
    const listingLoad = listingUrl ? egvoxApi<{ items: { status: string }[] }>(listingUrl).then((r) => r.items.map((i) => i.status)) : Promise.resolve<string[]>([]);
    listingLoad.then((items) => { if (alive) setListings(items); }).catch(() => { if (alive) setListings(null); });
    return () => { alive = false; };
  }, [persona, organizationId]);

  if (cases === undefined || listings === undefined) return null;

  const t = (en: string, id: string) => (isId ? id : en);
  const idState = persona === 'freelancer' ? identityState(cases, 'freelancer') : identityState(cases, 'organization', organizationId);
  const catState = persona === 'enterprise' ? 'done' : listingState(listings);
  const steps: Step[] = [];
  if (!hasName) steps.push({ key: 'name', state: 'todo', title: t('Add your full name', 'Lengkapi nama lengkap'), detail: t('Your profile has no name yet. Reviewers need it to match your identity documents.', 'Profil Anda belum memiliki nama. Reviewer membutuhkannya untuk mencocokkan dokumen identitas.'), href: p + '/account/profile', cta: t('Open profile', 'Buka profil') });

  const identityCopy: Record<StepState, [string, string]> = {
    todo: [t('Submit identity verification', 'Ajukan verifikasi identitas'), persona === 'freelancer' ? t('Complete onboarding and upload a photo ID (passport or national ID card) so EgvoX can verify you.', 'Selesaikan onboarding dan unggah kartu identitas berfoto (KTP-el atau paspor) agar EgvoX dapat memverifikasi Anda.') : t('Submit your organization for legal-identity verification and upload its documents.', 'Ajukan verifikasi identitas legal organisasi dan unggah dokumennya.')],
    pending: [t('Identity verification awaiting review', 'Verifikasi identitas menunggu review'), persona === 'freelancer' ? t('Upload a photo ID if you have not yet: passport, or your national ID card (e.g. KTP-el in Indonesia). PDF/JPEG/PNG. We will notify you once it is reviewed.', 'Unggah kartu identitas berfoto jika belum: KTP-el atau paspor (WNA: paspor atau kartu identitas nasional negara Anda). PDF/JPEG/PNG. Anda akan diberi notifikasi setelah direview.') : t('Upload your organization documents (business registration, tax ID, representative ID) if you have not yet. We will notify you once it is reviewed.', 'Unggah dokumen organisasi (registrasi usaha, NPWP/nomor pajak, identitas perwakilan) jika belum. Anda akan diberi notifikasi setelah direview.')],
    fix: [t('Identity verification needs changes', 'Verifikasi identitas perlu diperbaiki'), t('A reviewer asked for changes. Open the verification page to see the reason and upload corrected documents.', 'Reviewer meminta perbaikan. Buka halaman verifikasi untuk melihat alasannya dan unggah dokumen yang benar.')],
    done: [t('Identity verified', 'Identitas terverifikasi'), ''],
    unknown: [t('Identity verification status unavailable', 'Status verifikasi identitas belum dapat dimuat'), t('Open the verification page to check it.', 'Buka halaman verifikasi untuk mengeceknya.')],
  };
  const identityHref = idState === 'todo' && persona === 'freelancer' && !cases?.some((c) => c.subject_type === 'freelancer') ? p + '/onboarding/freelancer'
    : idState === 'todo' && persona !== 'freelancer' && !organizationId ? p + '/onboarding/' + persona : p + '/account/verification';
  steps.push({ key: 'identity', state: idState, title: identityCopy[idState][0], detail: identityCopy[idState][1], href: identityHref, cta: t('Go to identity verification', 'Ke verifikasi identitas') });

  if (persona !== 'enterprise') {
    const catalogCopy: Record<StepState, [string, string]> = persona === 'freelancer' ? {
      todo: [t('Complete your catalog profile', 'Lengkapi profil katalog'), t('Create a capability profile (services, devices, skills) and submit it for review so vendors can find and recruit you.', 'Buat profil kapabilitas (layanan, perangkat, keahlian) lalu kirim untuk review agar vendor dapat menemukan dan merekrut Anda.')],
      pending: [t('Catalog profile awaiting review', 'Profil katalog menunggu review'), t('Your profile is in the review queue. It appears in the public catalog once approved.', 'Profil Anda sedang dalam antrean review. Profil tampil di katalog publik setelah disetujui.')],
      fix: [t('Catalog profile needs changes', 'Profil katalog perlu diperbaiki'), t('Open your capability profile to see the reviewer note, update it and submit again.', 'Buka profil kapabilitas untuk melihat catatan reviewer, perbarui, lalu kirim ulang.')],
      done: [t('Catalog profile published', 'Profil katalog terpublikasi'), ''],
      unknown: [t('Catalog profile status unavailable', 'Status profil katalog belum dapat dimuat'), t('Open your capability profile to check it.', 'Buka profil kapabilitas untuk mengeceknya.')],
    } : {
      todo: [t('Publish your first project in the catalog', 'Publikasikan proyek pertama di katalog'), t('Create a project listing and submit it for moderation so freelancers can apply.', 'Buat listing proyek dan kirim untuk moderasi agar freelancer dapat melamar.')],
      pending: [t('Project listing awaiting moderation', 'Listing proyek menunggu moderasi'), t('It appears in the public catalog once approved.', 'Listing tampil di katalog publik setelah disetujui.')],
      fix: [t('Project listing needs changes', 'Listing proyek perlu diperbaiki'), t('Open the project to see the moderator note and resubmit.', 'Buka proyek untuk melihat catatan moderator lalu kirim ulang.')],
      done: [t('Project published', 'Proyek terpublikasi'), ''],
      unknown: [t('Project listing status unavailable', 'Status listing proyek belum dapat dimuat'), t('Open your projects to check it.', 'Buka daftar proyek untuk mengeceknya.')],
    };
    steps.push({ key: 'catalog', state: catState, title: catalogCopy[catState][0], detail: catalogCopy[catState][1], href: p + '/workspace?tab=services', cta: persona === 'freelancer' ? t('Go to catalog profile', 'Ke profil katalog') : t('Go to projects', 'Ke proyek') });
  }

  const open = steps.filter((s) => s.state !== 'done');
  if (!open.length) return null;
  const icon = (s: StepState) => s === 'done' ? <CheckCircle2 className="h-4 w-4 text-emerald-600" aria-hidden /> : s === 'pending' ? <Clock className="h-4 w-4 text-amber-700 dark:text-amber-300" aria-hidden /> : <Circle className="h-4 w-4 text-amber-700 dark:text-amber-300" aria-hidden />;

  return <section aria-labelledby="egvox-next-steps" className="rounded-2xl border border-amber-300 bg-amber-50 p-4 text-amber-950 dark:border-amber-700 dark:bg-amber-950/40 dark:text-amber-100 sm:p-5">
    <div className="flex items-start gap-3"><AlertTriangle className="mt-0.5 h-5 w-5 shrink-0 text-amber-600 dark:text-amber-300" aria-hidden />
      <div className="min-w-0 flex-1"><h2 id="egvox-next-steps" className="text-sm font-bold">{t('Complete your account to start working on EgvoX', 'Lengkapi akun Anda untuk mulai bekerja di EgvoX')}</h2>
        <p className="mt-1 text-xs">{t(`${open.length} step${open.length > 1 ? 's' : ''} left. This notice disappears automatically once everything is verified.`, `Tersisa ${open.length} langkah. Peringatan ini hilang otomatis setelah semuanya terverifikasi.`)}</p>
        <ol className="mt-3 space-y-3">{steps.map((s, i) => <li key={s.key} className="flex gap-2.5">
          <span className="mt-0.5">{icon(s.state)}</span>
          <div className="min-w-0 flex-1"><p className={'text-xs font-semibold ' + (s.state === 'done' ? 'line-through opacity-70' : '')}>{i + 1}. {s.title}</p>
            {s.state !== 'done' && s.detail ? <p className="mt-0.5 text-xs opacity-90">{s.detail}</p> : null}
            {s.state !== 'done' && s.href ? <Link href={s.href} className="mt-1.5 inline-flex h-8 items-center rounded-lg bg-amber-500 px-3 text-xs font-semibold text-amber-950 hover:bg-amber-400">{s.cta} →</Link> : null}</div>
        </li>)}</ol>
      </div></div>
  </section>;
}
