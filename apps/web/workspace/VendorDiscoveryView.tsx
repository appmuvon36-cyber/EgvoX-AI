'use client';

import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { egvoxApi, egvoxPublicApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import type { DiscoveryCandidateDTO, DiscoveryResultDTO, FreelancerRoleId, PublicFreelancerCapabilityDTO, RecruitmentRequestSummaryDTO, ShortlistEntryDTO } from '@/packages/api-contracts';

type Org = { id: string; kind: 'vendor' | 'enterprise'; legal_name: string };
type Project = { id: string; slug: string; title: string; status: string; activity_category: string };
type Application = { id: string; freelancer_user_id: string; status: string };

const ROLES: Array<[FreelancerRoleId, string, string]> = [
  ['freelancer_contributor', 'Video Contributor', 'Video Contributor'],
  ['freelancer_annotator', 'Data Annotator', 'Data Annotator'],
  ['freelancer_qa_specialist', 'QA Specialist', 'QA Specialist'],
];
const COMPONENT_LABEL: Record<string, [string, string]> = {
  capability_match: ['Kecocokan kapabilitas', 'Capability match'],
  specification_compatibility: ['Kompatibilitas spesifikasi', 'Specification compatibility'],
  verified_skills: ['Skill terverifikasi', 'Verified skills'],
  availability_capacity: ['Ketersediaan & kapasitas', 'Availability & capacity'],
  sla_fit: ['Kesesuaian SLA', 'SLA fit'],
  profile_completeness: ['Kelengkapan profil', 'Profile completeness'],
  performance_quality: ['Kualitas kerja diterima', 'Accepted-work quality'],
  fairness_exposure: ['Eksposur freelancer baru', 'New-freelancer exposure'],
};
const REASON_LABEL: Record<string, [string, string]> = {
  persona_role_inactive: ['Persona tidak aktif', 'Persona not active'],
  availability_unavailable: ['Tidak tersedia', 'Unavailable'],
  vendor_organization_member: ['Anggota organisasi Vendor', 'Member of this Vendor'],
  project_creator: ['Pembuat project', 'Project creator'],
  declared_conflict: ['Konflik dideklarasikan', 'Declared conflict'],
  qa_qualification_not_verified: ['Kualifikasi QA belum terverifikasi', 'QA qualification not verified'],
  qa_contributes_to_same_project: ['QA berkontribusi pada project yang sama', 'QA contributes to this project'],
  qa_reviewer_on_same_project: ['Sudah menjadi QA pada project ini', 'Already QA on this project'],
  location_outside_project_geography: ['Di luar geografi project', 'Outside project geography'],
  spec_mismatch: ['Spesifikasi wajib tidak cocok', 'Required specification mismatch'],
  spec_undeclared: ['Spesifikasi wajib tidak dideklarasikan', 'Required specification not declared'],
  listing_not_published: ['Listing tidak aktif', 'Listing not active'],
};
const card = 'rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5';
const input = 'mt-1 w-full rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-sm';

export const VendorDiscoveryView: React.FC = () => {
  const { locale } = useAppState();
  const id = locale === 'id';
  const t = (pair: [string, string] | undefined, fallback: string) => (pair ? (id ? pair[0] : pair[1]) : fallback);
  const [orgId, setOrgId] = useState('');
  const [projects, setProjects] = useState<Project[]>([]);
  const [projectId, setProjectId] = useState('');
  const [role, setRole] = useState<FreelancerRoleId>('freelancer_contributor');
  const [result, setResult] = useState<DiscoveryResultDTO | null>(null);
  const [shortlist, setShortlist] = useState<ShortlistEntryDTO[]>([]);
  const [applications, setApplications] = useState<Application[]>([]);
  const [requests, setRequests] = useState<RecruitmentRequestSummaryDTO[]>([]);
  const [catalogListing, setCatalogListing] = useState<PublicFreelancerCapabilityDTO | null>(null);
  const [loading, setLoading] = useState(true);
  const [searching, setSearching] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [questions, setQuestions] = useState<Record<string, string>>({});
  const [reasons, setReasons] = useState<Record<string, string>>({});
  const [selected, setSelected] = useState<string[]>([]);
  const [requestTitle, setRequestTitle] = useState('');
  const [requestScope, setRequestScope] = useState('');
  const [requestQuantity, setRequestQuantity] = useState('');

  const fail = (e: unknown, fallback: string) => setError(e instanceof Error ? e.message : fallback);

  const loadProjectData = useCallback(async (project: string, organization: string) => {
    const [s, a, r] = await Promise.all([
      egvoxApi<{ items: ShortlistEntryDTO[] }>('/vendor/projects/' + project + '/shortlist'),
      egvoxApi<{ items: Application[] }>('/vendor/projects/' + project + '/applications').catch(() => ({ items: [] as Application[] })),
      egvoxApi<{ items: RecruitmentRequestSummaryDTO[] }>('/recruitment/requests?organization_id=' + organization),
    ]);
    setShortlist(s.items || []);
    setApplications(a.items || []);
    setRequests((r.items || []).filter((x) => x.project_id === project));
  }, []);

  useEffect(() => {
    let active = true;
    void (async () => {
      try {
        const params = new URLSearchParams(window.location.search);
        const listingSlug = params.get('listing');
        const orgs = await egvoxApi<{ items: Org[] }>('/organizations');
        const vendor = (orgs.items || []).find((o) => o.kind === 'vendor');
        if (!vendor) return;
        await egvoxApi('/organizations/' + vendor.id + '/context', { method: 'POST', body: '{}' });
        const list = await egvoxApi<{ items: Project[] }>('/vendor/projects?organization_id=' + vendor.id);
        const open = (list.items || []).filter((p) => ['published', 'active'].includes(p.status));
        const wanted = params.get('project');
        const first = open.find((p) => p.id === wanted)?.id || open[0]?.id || '';
        const listing = listingSlug && /^[a-z0-9-]+$/.test(listingSlug)
          ? await egvoxPublicApi<PublicFreelancerCapabilityDTO>('public/services/' + listingSlug).catch(() => null) : null;
        if (!active) return;
        setOrgId(vendor.id);
        setProjects(open);
        setProjectId(first);
        setCatalogListing(listing);
        if (listing) setRole(listing.role_id as FreelancerRoleId);
        if (first) await loadProjectData(first, vendor.id);
      } catch (e) {
        if (active) setError(e instanceof Error ? e.message : (id?'Tidak dapat memuat workspace discovery':'Unable to load discovery workspace'));
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, [id, loadProjectData]);

  const runDiscovery = async () => {
    if (!projectId) return;
    setSearching(true); setError(''); setNotice('');
    try {
      setResult(await egvoxApi<DiscoveryResultDTO>('/vendor/projects/' + projectId + '/discovery?role=' + role + '&limit=50'));
    } catch (e) { fail(e, (id?'Discovery gagal':'Discovery failed')); } finally { setSearching(false); }
  };

  const refresh = async () => { if (projectId && orgId) await loadProjectData(projectId, orgId); };

  const addToShortlist = async (listingId: string, freelancerUserId: string | null, source: 'discovery' | 'catalog') => {
    setError(''); setNotice('');
    const application = freelancerUserId ? applications.find((a) => a.freelancer_user_id === freelancerUserId && ['submitted', 'viewed'].includes(a.status)) : undefined;
    try {
      await egvoxApi('/vendor/projects/' + projectId + '/shortlist', {
        method: 'POST',
        body: JSON.stringify(application ? { listing_id: listingId, source: 'application', application_id: application.id } : { listing_id: listingId, source }),
      });
      setNotice(id ? 'Kandidat ditambahkan ke shortlist. Shortlist bukan penawaran.' : 'Candidate added to shortlist. A shortlist is not an offer.');
      setResult((r) => r ? { ...r, items: r.items.map((c) => c.listing_id === listingId ? { ...c, shortlisted: true } : c) } : r);
      await refresh();
    } catch (e) { fail(e, (id?'Shortlist gagal':'Shortlist failed')); }
  };

  const inviteScreening = async (entryId: string) => {
    const list = (questions[entryId] || '').split('\n').map((q) => q.trim()).filter(Boolean);
    if (!list.length) { setError(id ? 'Tulis minimal satu pertanyaan screening.' : 'Write at least one screening question.'); return; }
    try {
      await egvoxApi('/vendor/shortlist/' + entryId + '/screening-invitations', { method: 'POST', body: JSON.stringify({ questions: list, expires_in_days: 7 }) });
      setQuestions((q) => ({ ...q, [entryId]: '' }));
      setNotice(id ? 'Undangan screening non-binding dikirim.' : 'Non-binding screening invitation sent.');
      await refresh();
    } catch (e) { fail(e, (id?'Undangan screening gagal':'Screening invitation failed')); }
  };

  const decide = async (entryId: string, decision: 'qualify' | 'not_qualify' | 'remove') => {
    const reason = (reasons[entryId] || '').trim();
    if (decision !== 'qualify' && !reason) { setError(id ? 'Alasan wajib diisi untuk keputusan ini.' : 'A reason is required for this decision.'); return; }
    try {
      await egvoxApi('/vendor/shortlist/' + entryId + '/decision', { method: 'POST', body: JSON.stringify({ decision, reason: reason || null }) });
      setSelected((s) => s.filter((x) => x !== entryId));
      await refresh();
    } catch (e) { fail(e, (id?'Keputusan gagal':'Decision failed')); }
  };

  const createRequest = async (e: React.FormEvent) => {
    e.preventDefault(); setError(''); setNotice('');
    try {
      await egvoxApi('/recruitment/requests', {
        method: 'POST',
        body: JSON.stringify({ project_id: projectId, role_id: role, title: requestTitle, scope_summary: requestScope,
          quantity: requestQuantity ? Number(requestQuantity) : null, shortlist_entry_ids: selected }),
      });
      setSelected([]); setRequestTitle(''); setRequestScope(''); setRequestQuantity('');
      setNotice(id ? 'Permintaan rekrutmen dibuat. Siapkan penawaran privat di menu Rekrutmen; penawaran hanya terkirim bila saldo settled mencukupi.' : 'Recruitment request created. Prepare private offers under Recruitment; an offer is sent only when settled balance covers it.');
      await refresh();
    } catch (err) { fail(err, (id?'Request rekrutmen gagal':'Recruitment request failed')); }
  };

  const cancelRequest = async (requestId: string) => {
    const reason = window.prompt(id ? 'Alasan pembatalan' : 'Cancellation reason');
    if (!reason) return;
    try {
      await egvoxApi('/recruitment/requests/' + requestId + '/cancel', { method: 'POST', body: JSON.stringify({ reason }) });
      await refresh();
    } catch (e) { fail(e, (id?'Pembatalan gagal':'Cancel failed')); }
  };

  const recruitable = shortlist.filter((s) => s.role_id === role && ['shortlisted', 'screening_responded', 'qualified'].includes(s.status));

  if (loading) return <main className="mx-auto max-w-6xl p-6"><div className="h-48 animate-pulse rounded-2xl bg-[var(--egvox-bg-subtle)]" /></main>;
  if (!orgId) return <main className="mx-auto max-w-5xl p-6"><h1 className="text-2xl font-bold">{id ? 'Discovery Freelancer' : 'Freelancer Discovery'}</h1>{error && <div role="alert" className="mt-4 rounded-xl border border-red-300 bg-red-50 p-3 text-sm text-red-800">{error} <Link href="/login?next=%2Fvendor%2Fdiscovery" className="font-semibold underline">{id ? 'Masuk' : 'Sign in'}</Link></div>}<div className="mt-6 rounded-2xl border p-6"><p className="text-sm">{id ? 'Discovery hanya tersedia untuk organisasi Vendor terverifikasi.' : 'Discovery is available to verified Vendor organizations only.'}</p><Link href="/vendor/portal" className="mt-4 inline-block text-sm font-semibold text-[#027F86]">{id ? 'Buka Vendor Portal' : 'Open Vendor Portal'} →</Link></div></main>;

  return <main className="mx-auto max-w-7xl space-y-6 px-4 py-6 sm:px-6 lg:px-8">
    <header className="flex flex-wrap items-end justify-between gap-3">
      <div><p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">{id?'EgvoX · Workspace Vendor':'EgvoX · Vendor Workspace'}</p><h1 className="mt-1 text-2xl font-bold">{id ? 'Discovery, Matching & Shortlist' : 'Discovery, Matching & Shortlist'}</h1><p className="mt-1 max-w-3xl text-sm text-[var(--egvox-text-secondary)]">{id ? 'Temukan talenta yang memenuhi syarat untuk project yang dipublikasikan. Ranking deterministik tanpa harga; harga hanya muncul di penawaran privat (fase berikutnya).' : 'Find eligible talent for your published project. Deterministic ranking without price; commercial terms appear only in private offers (later phase).'}</p></div>
      <Link href="/vendor/portal" className="text-xs font-semibold text-[#027F86]">← Vendor Portal</Link>
    </header>
    {error && <div role="alert" className="rounded-xl border border-red-300 bg-red-50 p-3 text-sm text-red-800">{error}</div>}
    {notice && <div role="status" className="rounded-xl border border-emerald-300 bg-emerald-50 p-3 text-sm text-emerald-800">{notice}</div>}
    {!projects.length ? <section className={card}><p className="text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada project yang dipublikasikan. Discovery tersedia setelah project disetujui dan dipublikasikan.' : 'No published projects yet. Discovery becomes available after a project is approved and published.'}</p></section> : <>
      <section className={card}>
        <div className="grid gap-3 md:grid-cols-[2fr_1fr_auto] md:items-end">
          <label className="text-xs font-semibold">{id ? 'Project dipublikasikan' : 'Published project'}<select value={projectId} onChange={async (e) => { setProjectId(e.target.value); setResult(null); setSelected([]); try { await loadProjectData(e.target.value, orgId); } catch (err) { fail(err, (id?'Tidak dapat memuat project':'Unable to load project')); } }} className={input}>{projects.map((p) => <option key={p.id} value={p.id}>{p.title}</option>)}</select></label>
          <label className="text-xs font-semibold">{id ? 'Peran' : 'Role'}<select value={role} onChange={(e) => { setRole(e.target.value as FreelancerRoleId); setResult(null); setSelected([]); }} className={input}>{ROLES.map(([value, labelId, labelEn]) => <option key={value} value={value}>{id ? labelId : labelEn}</option>)}</select></label>
          <button type="button" onClick={() => void runDiscovery()} disabled={searching} className="rounded-xl bg-[#027F86] px-5 py-2.5 text-sm font-semibold text-white disabled:opacity-60">{searching ? (id ? 'Mencari…' : 'Searching…') : (id ? 'Cari kandidat' : 'Find candidates')}</button>
        </div>
        {catalogListing && <div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-[#027F86]/30 bg-[#027F86]/5 p-3 text-sm"><span>{id ? 'Dari katalog:' : 'From catalog:'} <strong>{catalogListing.title}</strong> · {catalogListing.public_handle}</span><button type="button" onClick={() => void addToShortlist(catalogListing.id, null, 'catalog')} className="rounded-lg bg-[#027F86] px-3 py-2 text-xs font-semibold text-white">{id ? 'Tambahkan ke shortlist project ini' : 'Add to this project shortlist'}</button></div>}
      </section>

      {result && <section className={card}>
        <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-bold">{id ? 'Kandidat memenuhi syarat' : 'Eligible candidates'} ({result.eligible}/{result.evaluated})</h2><span className="rounded-lg bg-[var(--egvox-bg-subtle)] px-3 py-1 text-xs font-semibold">Ranking policy v{result.policy_version}</span></div>
        <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Syarat wajib dievaluasi lebih dulu; harga tidak pernah menjadi sinyal ranking.' : 'Mandatory eligibility is evaluated first; price is never a ranking signal.'}</p>
        {Object.keys(result.excluded_reasons).length > 0 && <div className="mt-3 flex flex-wrap gap-2">{Object.entries(result.excluded_reasons).map(([key, count]) => <span key={key} className="rounded-md border border-[var(--egvox-border-default)] px-2 py-1 text-[11px]">{t(REASON_LABEL[key], key)}: {count}</span>)}</div>}
        <div className="mt-4 divide-y divide-[var(--egvox-border-default)]">{result.items.map((c: DiscoveryCandidateDTO) => <article key={c.listing_id} className="py-4">
          <div className="flex flex-wrap items-start justify-between gap-3"><div><p className="font-semibold">{c.listing_title}</p><p className="text-xs text-[var(--egvox-text-muted)]">{c.public_handle} · {c.city}, {c.country_code} · {c.availability_status} · {c.capacity_units}/{c.capacity_period} · SLA {c.sla_response_hours}h · {c.qualification_status === 'verified' ? (id ? 'Kualifikasi terverifikasi' : 'Qualifications verified') : (id ? 'Kualifikasi belum diverifikasi' : 'Qualifications not verified')}</p>{applications.some((a) => a.freelancer_user_id === c.freelancer_user_id) && <span className="mt-1 inline-block rounded-md bg-[#027F86]/10 px-2 py-0.5 text-[11px] font-semibold text-[#027F86]">{id ? 'Sudah melamar project ini' : 'Applied to this project'}</span>}</div>
            <div className="flex items-center gap-3"><span className="text-2xl font-bold tabular-nums">{c.score.toFixed(1)}</span><Link href={'/services/' + c.listing_slug} className="rounded-lg border px-3 py-2 text-xs font-semibold">{id ? 'Lihat' : 'View'}</Link><button type="button" disabled={c.shortlisted} onClick={() => void addToShortlist(c.listing_id, c.freelancer_user_id, 'discovery')} className="rounded-lg bg-[#027F86] px-3 py-2 text-xs font-semibold text-white disabled:opacity-50">{c.shortlisted ? (id ? 'Di shortlist' : 'Shortlisted') : 'Shortlist'}</button></div></div>
          <details className="mt-2"><summary className="cursor-pointer text-xs font-semibold text-[var(--egvox-text-secondary)]">{id ? 'Rincian skor & spesifikasi' : 'Score breakdown & specification'}</summary><div className="mt-2 grid gap-2 sm:grid-cols-2 lg:grid-cols-4">{Object.entries(c.components).map(([key, comp]) => <div key={key} className="rounded-lg border border-[var(--egvox-border-default)] p-2 text-[11px]"><p className="font-semibold">{t(COMPONENT_LABEL[key], key)}</p><p className="text-[var(--egvox-text-muted)]">{comp.status === 'scored' ? `${Math.round((comp.value || 0) * 100)}% · w${comp.weight}` : comp.status === 'insufficient_sample' ? (id ? 'Sampel belum cukup' : 'Insufficient sample') : (id ? 'Tidak berlaku' : 'Not applicable')}</p></div>)}</div>{c.specification.length > 0 && <ul className="mt-2 space-y-1 text-[11px]">{c.specification.map((s) => <li key={s.field}>{s.field} · {s.requirement} · <strong>{s.status}</strong></li>)}</ul>}</details>
        </article>)}</div>
        {result.items.length === 0 && <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada kandidat yang memenuhi syarat wajib untuk peran ini.' : 'No candidates currently meet the mandatory requirements for this role.'}</p>}
      </section>}

      <section className={card}>
        <h2 className="font-bold">{id ? 'Shortlist Kandidat' : 'Candidate Shortlist'}</h2>
        <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Screening bersifat non-binding: bukan penawaran kerja dan tidak menjamin pekerjaan atau pembayaran.' : 'Screening is non-binding: it is not a job offer and guarantees neither work nor payment.'}</p>
        <div className="mt-3 divide-y divide-[var(--egvox-border-default)]">{shortlist.map((s) => <article key={s.id} className="py-4 text-sm">
          <div className="flex flex-wrap items-start justify-between gap-2"><div className="flex items-start gap-2">{s.role_id === role && ['shortlisted', 'screening_responded', 'qualified'].includes(s.status) && <input type="checkbox" aria-label={id ? 'Pilih untuk recruitment request' : 'Select for recruitment request'} checked={selected.includes(s.id)} onChange={(e) => setSelected((x) => e.target.checked ? [...x, s.id] : x.filter((v) => v !== s.id))} className="mt-1" />}<div><p className="font-semibold">{s.listing_title} · {s.public_handle}</p><p className="text-xs text-[var(--egvox-text-muted)]">{s.role_id.replace('freelancer_', '').replaceAll('_', ' ')} · {s.source} · {s.status} · {id ? 'skor' : 'score'} {s.match_score.toFixed(1)} (v{s.policy_version})</p>{s.decision_reason && <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{s.decision_reason}</p>}</div></div></div>
          {s.latest_screening && <div className="mt-2 rounded-lg bg-[var(--egvox-bg-canvas)] p-3 text-xs"><p className="font-semibold">{id ? 'Screening' : 'Screening'} · {s.latest_screening.status}</p><ol className="mt-1 list-decimal space-y-1 pl-4">{s.latest_screening.questions.map((q, i) => <li key={i}>{q}{s.latest_screening?.answers?.[String(i)] && <p className="text-[var(--egvox-text-secondary)]">→ {s.latest_screening.answers[String(i)]}</p>}</li>)}</ol></div>}
          {s.status === 'shortlisted' && <div className="mt-2"><label className="text-xs font-semibold">{id ? 'Pertanyaan screening (satu per baris, tanpa harga)' : 'Screening questions (one per line, no pricing)'}<textarea value={questions[s.id] || ''} onChange={(e) => setQuestions((q) => ({ ...q, [s.id]: e.target.value }))} className={input + ' min-h-16 text-xs'} /></label><button type="button" onClick={() => void inviteScreening(s.id)} className="mt-2 rounded-lg border px-3 py-2 text-xs font-semibold">{id ? 'Kirim undangan screening' : 'Send screening invitation'}</button></div>}
          {s.status !== 'removed' && <div className="mt-2 flex flex-wrap items-center gap-2"><input value={reasons[s.id] || ''} onChange={(e) => setReasons((r) => ({ ...r, [s.id]: e.target.value }))} placeholder={id ? 'Alasan keputusan' : 'Decision reason'} aria-label={id ? 'Alasan keputusan' : 'Decision reason'} className="min-w-0 flex-1 rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-xs" />{['shortlisted', 'screening_responded'].includes(s.status) && <><button type="button" onClick={() => void decide(s.id, 'qualify')} className="rounded-md border px-2 py-1 text-xs">{id ? 'Lolos' : 'Qualify'}</button><button type="button" onClick={() => void decide(s.id, 'not_qualify')} className="rounded-md border px-2 py-1 text-xs">{id ? 'Tidak lolos' : 'Not qualified'}</button></>}<button type="button" onClick={() => void decide(s.id, 'remove')} className="rounded-md border px-2 py-1 text-xs">{id ? 'Hapus' : 'Remove'}</button></div>}
        </article>)}</div>
        {shortlist.length === 0 && <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Shortlist masih kosong.' : 'The shortlist is empty.'}</p>}
      </section>

      <section className={card}>
        <h2 className="font-bold">{id ? 'Draft Recruitment Request' : 'Draft Recruitment Request'}</h2>
        <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Kandidat dipilih dari shortlist untuk peran yang sama. Penawaran privat, pengecekan dana, reservasi, perjanjian dan Work Order diproses di alur Penawaran & Work Order.' : 'Candidates are selected from the shortlist for the same role. Private offers, funds checks, reservations, agreements and Work Orders are handled in the Offers & Work Orders flow.'}</p>
        <form onSubmit={createRequest} className="mt-3 grid gap-3 md:grid-cols-2">
          <label className="text-xs font-semibold">{id ? 'Judul' : 'Title'}<input required minLength={5} value={requestTitle} onChange={(e) => setRequestTitle(e.target.value)} className={input} /></label>
          <label className="text-xs font-semibold">{id ? 'Kuantitas (opsional)' : 'Quantity (optional)'}<input type="number" min="1" value={requestQuantity} onChange={(e) => setRequestQuantity(e.target.value)} className={input} /></label>
          <label className="text-xs font-semibold md:col-span-2">{id ? 'Ringkasan scope' : 'Scope summary'}<textarea required minLength={20} value={requestScope} onChange={(e) => setRequestScope(e.target.value)} className={input + ' min-h-20'} /></label>
          <div className="md:col-span-2 flex flex-wrap items-center gap-3"><button disabled={!selected.length} className="rounded-xl bg-[#027F86] px-5 py-2.5 text-sm font-semibold text-white disabled:opacity-50">{id ? 'Buat draft request' : 'Create draft request'} ({selected.length})</button><span className="text-xs text-[var(--egvox-text-muted)]">{recruitable.length} {id ? 'kandidat dapat dipilih' : 'selectable candidates'}</span></div>
        </form>
        <div className="mt-4 divide-y divide-[var(--egvox-border-default)]">{requests.map((r) => <div key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-3 text-sm"><div><p className="font-semibold">{r.title}</p><p className="text-xs text-[var(--egvox-text-muted)]">{r.status} · v{r.project_version} · {r.candidate_count} {id ? 'kandidat' : 'candidates'} · {new Date(r.created_at).toLocaleString()}</p></div>{r.status === 'draft' && <button type="button" onClick={() => void cancelRequest(r.id)} className="rounded-lg border px-3 py-2 text-xs font-semibold">{id ? 'Batalkan' : 'Cancel'}</button>}</div>)}</div>
        {requests.length === 0 && <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada recruitment request untuk project ini.' : 'No recruitment requests for this project yet.'}</p>}
      </section>
    </>}
  </main>;
};
