'use client';
// Phase 07 — Recruitment Requests, private offers, structured negotiation, agreements and Work Orders (fail-closed funding).
import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { WorkOrderMediaSection } from './MediaViews';
import { WorkOrderCaptureSection } from './CaptureViews';
import { WorkOrderQaSection } from './QaViews';
import { card, FeeVersion, FeeWaterfall, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill, toMinor } from './recruitment-ui';

type Org = { id: string; kind: 'vendor' | 'enterprise'; legal_name: string };
type RequestSummary = { id: string; project_id: string; project_version: number; role_id: string; title: string; status: string; created_at: string; project_title: string; candidate_count: number };
type RequestDetail = RequestSummary & { scope_summary: string; candidates: { freelancer_user_id: string; listing_id: string; public_handle: string; headline: string; listing_title: string; match_score: number }[] };
type Funding = { region: 'international' | 'indonesia'; provider: string; currency: string; provider_configured: boolean; billing_profile: boolean; available_minor: number; notice: string | null };
type Version = FeeVersion & { version_number: number; author_role: 'recruiter' | 'freelancer'; action: string; terms: Record<string, any>; changed_fields: string[]; reason: string; created_at: string };
type Offer = { id: string; request_id: string; status: string; current_version: number; currency: string; project_title: string; vendor_name: string; expires_at: string | null; sent_at: string | null; latest_version?: Version };
type OfferDetail = Offer & { viewer_role: 'recruiter' | 'freelancer'; clarifications: { id: string; asked_role: string; topic: string; question: string; answer: string | null; status: string }[]; agreement: { id: string; status: string } | null; eligibility_checks?: { result: string; reasons: string[]; funds_status: string; created_at: string }[]; reserved_minor?: number };

const useLocale = () => { const { locale } = useAppState(); return { locale, id: locale === 'id' }; };
const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);

export async function activeVendorOrg(): Promise<Org | null> {
  const orgs = await egvoxApi<{ items: Org[] }>('/organizations');
  const vendor = (orgs.items || []).find((o) => o.kind === 'vendor') || null;
  if (vendor) await egvoxApi('/organizations/' + vendor.id + '/context', { method: 'POST', body: '{}' });
  return vendor;
}

// ------------------------------------------------------------------------------------------- offer terms form
type TermsDraft = { scope: string; deliverables: string; volume: string; units: string; price_basis: string; currency: string; gross: string; milestones: string;
  deadline: string; sla: string; revisions: string; acceptance: string; license: string; territory: string; duration: string; permitted_use: string; consent: string; cancellation: string; dispute: string };
const emptyTerms: TermsDraft = { scope: '', deliverables: '', volume: '', units: 'clips', price_basis: 'clip', currency: 'IDR', gross: '', milestones: '', deadline: '', sla: '48', revisions: '2',
  acceptance: '', license: '', territory: '', duration: '', permitted_use: '', consent: '', cancellation: '', dispute: 'Disputes follow the EgvoX structured dispute workflow.' };
const lines = (v: string) => v.split('\n').map((x) => x.trim()).filter(Boolean);

function buildTerms(d: TermsDraft): { terms?: Record<string, unknown>; error?: string } {
  const gross = toMinor(d.gross, d.currency);
  if (gross === null || gross <= 0) return { error: 'Enter a valid gross amount.' };
  const milestones = [];
  for (const line of lines(d.milestones)) {
    const [title, due, amount] = line.split('|').map((x) => x.trim());
    const minor = toMinor(amount || '', d.currency);
    if (!title || minor === null) return { error: 'Milestones: one per line as "Title | YYYY-MM-DD | amount".' };
    milestones.push({ title, due_at: due ? new Date(due + 'T00:00:00Z').toISOString() : null, amount_minor: minor });
  }
  if (!milestones.length) milestones.push({ title: 'Final delivery', due_at: d.deadline ? new Date(d.deadline).toISOString() : null, amount_minor: gross });
  if (milestones.reduce((s, m) => s + m.amount_minor, 0) !== gross) return { error: 'Milestone amounts must add up exactly to the gross amount.' };
  if (!d.deadline) return { error: 'A deadline is required.' };
  return { terms: { scope: d.scope, deliverables: lines(d.deliverables), volume: Number(d.volume), units: d.units, assumptions: '', price_basis: d.price_basis, currency: d.currency,
    freelancer_gross_minor: gross, milestones, deadline: new Date(d.deadline).toISOString(), sla_response_hours: Number(d.sla), revision_limit: Number(d.revisions),
    acceptance_criteria: lines(d.acceptance), rights: { license: d.license, territory: d.territory, duration: d.duration, permitted_use: d.permitted_use },
    consent_duties: d.consent, cancellation_terms: d.cancellation, dispute_terms: d.dispute } };
}

const TERMS_ERROR_ID: Record<string, string> = { 'Enter a valid gross amount.': 'Masukkan jumlah gross yang valid.', 'Milestone amounts must add up exactly to the gross amount.': 'Jumlah milestone harus tepat sama dengan jumlah gross.' };
export const OfferTermsForm: React.FC<{ submitLabel: string; withReason?: boolean; currency?: string; onSubmit: (terms: Record<string, unknown>, reason: string) => Promise<void> }> = ({ submitLabel, withReason, currency, onSubmit }) => {
  const { id } = useLocale();
  // The offer currency is fixed by the vendor's payment region (ADR-0003): USD = International/Stripe, IDR = Indonesia/Midtrans.
  const [d, setD] = useState<TermsDraft>({ ...emptyTerms, currency: currency || emptyTerms.currency, dispute: id ? 'Sengketa mengikuti alur sengketa terstruktur EgvoX.' : emptyTerms.dispute }); const [reason, setReason] = useState(''); const [error, setError] = useState('');
  const field = (key: keyof TermsDraft, label: string, props: Record<string, unknown> = {}) => <label className="text-xs font-semibold">{label}<input value={d[key]} onChange={(e) => setD({ ...d, [key]: e.target.value })} className={input} {...props} /></label>;
  const area = (key: keyof TermsDraft, label: string) => <label className="text-xs font-semibold md:col-span-2">{label}<textarea value={d[key]} onChange={(e) => setD({ ...d, [key]: e.target.value })} className={input + ' min-h-16'} /></label>;
  return <form className="mt-3 grid gap-3 md:grid-cols-2" onSubmit={async (e) => { e.preventDefault(); setError(''); const built = buildTerms(d); if (built.error || !built.terms) { setError(id ? (TERMS_ERROR_ID[built.error || ''] || 'Ketentuan tidak valid') : (built.error || 'Invalid terms')); return; } try { await onSubmit(built.terms, reason); } catch (err) { setError(errorText(err, (id?'Penawaran tidak dapat disimpan':'Offer could not be saved'))); } }}>
    {area('scope', id ? 'Scope pekerjaan' : 'Work scope')}
    {area('deliverables', id ? 'Deliverable (satu per baris)' : 'Deliverables (one per line)')}
    {field('volume', id ? 'Volume' : 'Volume', { type: 'number', min: 1, required: true })}{field('units', id ? 'Unit' : 'Units', { required: true })}
    <label className="text-xs font-semibold">{id ? 'Dasar harga' : 'Price basis'}<select value={d.price_basis} onChange={(e) => setD({ ...d, price_basis: e.target.value })} className={input}>{['fixed', 'hourly', 'accepted_video_hour', 'session', 'task', 'frame', 'clip', 'annotation_unit', 'qa_unit', 'project', 'milestone'].map((v) => <option key={v} value={v}>{v}</option>)}</select></label>
    <label className="text-xs font-semibold">{id ? 'Mata uang' : 'Currency'}<select value={d.currency} disabled={Boolean(currency)} onChange={(e) => setD({ ...d, currency: e.target.value })} className={input}>{(currency ? [currency] : ['IDR', 'USD']).map((c) => <option key={c}>{c}</option>)}</select></label>
    {field('gross', id ? 'Bruto freelancer (unit mayor)' : 'Freelancer gross (major units)', { inputMode: 'decimal', required: true })}
    {field('deadline', 'Deadline', { type: 'datetime-local', required: true })}
    {area('milestones', id ? 'Milestone: "Judul | YYYY-MM-DD | jumlah" per baris (total = bruto)' : 'Milestones: "Title | YYYY-MM-DD | amount" per line (sum = gross)')}
    {field('sla', id ? 'SLA respons (jam)' : 'Response SLA (hours)', { type: 'number', min: 1 })}{field('revisions', id ? 'Batas revisi' : 'Revision limit', { type: 'number', min: 0 })}
    {area('acceptance', id ? 'Kriteria penerimaan (satu per baris)' : 'Acceptance criteria (one per line)')}
    {field('license', id ? 'Lisensi' : 'License', { required: true })}{field('territory', id ? 'Wilayah' : 'Territory', { required: true })}
    {field('duration', id ? 'Durasi' : 'Duration', { required: true })}{field('permitted_use', id ? 'Penggunaan diizinkan' : 'Permitted use', { required: true })}
    {area('consent', id ? 'Kewajiban consent' : 'Consent duties')}{area('cancellation', id ? 'Ketentuan pembatalan & refund' : 'Cancellation & refund terms')}{area('dispute', id ? 'Ketentuan sengketa' : 'Dispute terms')}
    {withReason && <label className="text-xs font-semibold md:col-span-2">{id ? 'Alasan perubahan' : 'Reason for change'}<input required minLength={3} value={reason} onChange={(e) => setReason(e.target.value)} className={input} /></label>}
    {error && <p role="alert" className="text-xs text-red-700 md:col-span-2">{error}</p>}
    <div className="md:col-span-2"><button className={primaryBtn}>{submitLabel}</button></div>
  </form>;
};

// ------------------------------------------------------------------------------------------- vendor recruitment
export const VendorRecruitmentView: React.FC = () => {
  const { locale, id } = useLocale();
  const [org, setOrg] = useState<Org | null>(null); const [requests, setRequests] = useState<RequestSummary[]>([]); const [offers, setOffers] = useState<Offer[]>([]);
  const [funding, setFunding] = useState<Funding | null>(null);
  const [selected, setSelected] = useState<RequestDetail | null>(null); const [offerFor, setOfferFor] = useState('');
  const [loading, setLoading] = useState(true); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [openForm, setOpenForm] = useState({ acceptance: '', license: '', territory: '', duration: '', permitted_use: '', consent: '', security: '', cancellation: '' });

  const fetchOrgData = useCallback(async (orgId: string) => {
    const [r, o, f] = await Promise.all([
      egvoxApi<{ items: RequestSummary[] }>('/recruitment/requests?organization_id=' + orgId),
      egvoxApi<{ items: Offer[] }>('/recruitment/offers?organization_id=' + orgId),
      egvoxApi<Funding>('/vendor/organizations/' + orgId + '/recruitment-funding'),
    ]);
    return { requests: r.items || [], offers: o.items || [], funding: f };
  }, []);
  const apply = (data: Awaited<ReturnType<typeof fetchOrgData>>) => { setRequests(data.requests); setOffers(data.offers); setFunding(data.funding); };
  useEffect(() => { let active = true; void (async () => { try { const vendor = await activeVendorOrg(); if (!active) return; setOrg(vendor); if (vendor) { const data = await fetchOrgData(vendor.id); if (active) { setRequests(data.requests); setOffers(data.offers); setFunding(data.funding); } } } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat rekrutmen':'Unable to load recruitment'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id, fetchOrgData]);
  const reload = async () => { if (org) apply(await fetchOrgData(org.id)); if (selected) setSelected(await egvoxApi<RequestDetail>('/recruitment/requests/' + selected.id)); };
  const select = async (requestId: string) => { setError(''); try { setSelected(await egvoxApi<RequestDetail>('/recruitment/requests/' + requestId)); setOfferFor(''); } catch (e) { setError(errorText(e, (id?'Tidak dapat memuat request':'Unable to load request'))); } };
  const openRequest = async (e: React.FormEvent) => { e.preventDefault(); if (!selected) return; try { await egvoxApi('/recruitment/requests/' + selected.id + '/open', { method: 'POST', body: JSON.stringify({ acceptance_criteria: lines(openForm.acceptance), rights_terms: { license: openForm.license, territory: openForm.territory, duration: openForm.duration, permitted_use: openForm.permitted_use }, consent_responsibilities: openForm.consent, data_security_terms: openForm.security, cancellation_terms: openForm.cancellation }) }); setNotice(id ? 'Recruitment request dibuka.' : 'Recruitment request opened.'); await reload(); } catch (err) { setError(errorText(err, (id?'Gagal membuka':'Open failed'))); } };
  const createOffer = async (terms: Record<string, unknown>) => { if (!selected) return; await egvoxApi('/recruitment/requests/' + selected.id + '/offers', { method: 'POST', body: JSON.stringify({ freelancer_user_id: offerFor, terms }) }); setOfferFor(''); setNotice(id ? 'Draft penawaran privat disimpan.' : 'Private offer draft saved.'); await reload(); };

  if (loading) return <main className="mx-auto max-w-6xl p-6"><LoadingBlock /></main>;
  if (!org) return <main className="mx-auto max-w-5xl p-6"><Notice error={error} /><p className="mt-4 text-sm">{id ? 'Rekrutmen hanya untuk organisasi Vendor.' : 'Recruitment is available to Vendor organizations only.'}</p></main>;
  return <main className="mx-auto max-w-7xl space-y-6 px-4 py-6 sm:px-6 lg:px-8">
    <header><p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">{id?'EgvoX · Workspace Vendor':'EgvoX · Vendor Workspace'}</p><h1 className="mt-1 text-2xl font-bold">{id ? 'Rekrutmen & Penawaran Privat' : 'Recruitment & Private Offers'}</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{org.legal_name}</p></header>
    <Notice error={error} notice={notice} />
    {funding && <div className={'rounded-xl border p-3 text-sm ' + (funding.provider_configured ? 'border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)]' : 'border-amber-300 bg-amber-50 text-amber-900')}>
      <p><strong>{funding.region === 'indonesia' ? 'Indonesia · Midtrans · IDR' : (id ? 'Internasional · Stripe · USD' : 'International · Stripe · USD')}</strong> · {id ? 'Saldo tersedia (settled)' : 'Available settled balance'}: <strong className="tabular-nums">{formatMinor(funding.available_minor, funding.currency, locale)}</strong></p>
      <p className="mt-1 text-xs">{!funding.provider_configured ? (id ? 'Payment provider untuk wilayah ini belum dikonfigurasi. Draft dapat disiapkan, tetapi penawaran binding tidak dapat dikirim (fail-closed).' : funding.notice)
        : (id ? 'Penawaran hanya dapat dikirim bila saldo settled mencukupi total komitmen; dana direservasi saat dikirim dan dilepas bila penawaran ditolak, ditarik atau kedaluwarsa.' : funding.notice)}</p>
      <Link href="/billing" className="mt-2 inline-block text-xs font-semibold text-[#027F86]">{id ? 'Top-up Saldo Rekrutmen →' : 'Top up Recruitment Balance →'}</Link></div>}
    <section className={card}><h2 className="font-bold">{id ? 'Recruitment Request' : 'Recruitment Requests'}</h2>
      <div className="mt-3 divide-y divide-[var(--egvox-border-default)]">{requests.map((r) => <button key={r.id} type="button" onClick={() => void select(r.id)} className="flex w-full flex-wrap items-center justify-between gap-2 py-3 text-left text-sm"><span><span className="font-semibold">{r.title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{r.project_title} · v{r.project_version} · {r.candidate_count} {id ? 'kandidat' : 'candidates'}</span></span><StatusPill value={r.status} /></button>)}</div>
      {!requests.length && <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada request. Buat dari shortlist di ' : 'No requests yet. Create one from the shortlist in '}<Link href="/vendor/discovery" className="font-semibold text-[#027F86]">Discovery</Link>.</p>}
    </section>
    {selected && <section className={card}>
      <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-bold">{selected.title}</h2><StatusPill value={selected.status} /></div>
      <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{selected.scope_summary}</p>
      {selected.status === 'draft' && <form onSubmit={openRequest} className="mt-4 grid gap-3 md:grid-cols-2"><p className="text-xs text-[var(--egvox-text-muted)] md:col-span-2">{id ? 'Lengkapi ketentuan request (tanpa harga) untuk membukanya.' : 'Complete the request terms (no pricing) to open it.'}</p>
        {([['acceptance', id ? 'Kriteria penerimaan (per baris)' : 'Acceptance criteria (per line)'], ['license', id ? 'Lisensi' : 'License'], ['territory', id ? 'Wilayah' : 'Territory'], ['duration', id ? 'Durasi' : 'Duration'], ['permitted_use', id ? 'Penggunaan diizinkan' : 'Permitted use'], ['consent', id ? 'Tanggung jawab consent' : 'Consent responsibilities'], ['security', id ? 'Keamanan data' : 'Data security'], ['cancellation', id ? 'Pembatalan' : 'Cancellation']] as const).map(([k, label]) => <label key={k} className="text-xs font-semibold">{label}<input required value={openForm[k]} onChange={(e) => setOpenForm({ ...openForm, [k]: e.target.value })} className={input} /></label>)}
        <div className="md:col-span-2"><button className={primaryBtn}>{id ? 'Buka request' : 'Open request'}</button></div></form>}
      {['open', 'offer_preparation', 'partially_filled'].includes(selected.status) && <div className="mt-4 divide-y divide-[var(--egvox-border-default)]">{selected.candidates.map((c) => <div key={c.freelancer_user_id} className="py-3 text-sm"><div className="flex flex-wrap items-center justify-between gap-2"><span><strong>{c.listing_title}</strong> · {c.public_handle} · {id ? 'skor' : 'score'} {c.match_score.toFixed(1)}</span><button type="button" onClick={() => setOfferFor(offerFor === c.freelancer_user_id ? '' : c.freelancer_user_id)} className={secondaryBtn}>{id ? 'Siapkan penawaran privat' : 'Prepare private offer'}</button></div>
        {offerFor === c.freelancer_user_id && <OfferTermsForm submitLabel={id ? 'Simpan draft penawaran' : 'Save offer draft'} currency={funding?.currency} onSubmit={createOffer} />}</div>)}</div>}
    </section>}
    <section className={card}><h2 className="font-bold">{id ? 'Penawaran Privat' : 'Private Offers'}</h2>
      <div className="mt-3 divide-y divide-[var(--egvox-border-default)]">{offers.map((o) => <Link key={o.id} href={'/vendor/offers/' + o.id} className="flex flex-wrap items-center justify-between gap-2 py-3 text-sm"><span><span className="font-semibold">{o.project_title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">v{o.current_version} · {o.latest_version ? formatMinor(o.latest_version.recruiter_total_minor, o.currency, locale) : '—'}</span></span><StatusPill value={o.status} /></Link>)}</div>
      {!offers.length && <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada penawaran.' : 'No offers yet.'}</p>}
    </section>
  </main>;
};

// ------------------------------------------------------------------------------------------- offer detail (both parties)
export const OfferDetailView: React.FC<{ offerId: string }> = ({ offerId }) => {
  const { locale, id } = useLocale();
  const [offer, setOffer] = useState<OfferDetail | null>(null); const [versions, setVersions] = useState<Version[]>([]);
  const [loading, setLoading] = useState(true); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [mode, setMode] = useState<'' | 'revise' | 'counter'>(''); const [counter, setCounter] = useState({ gross: '', milestones: '', deadline: '', revisions: '', reason: '' });
  const [clar, setClar] = useState({ topic: 'scope', question: '' }); const [answers, setAnswers] = useState<Record<string, string>>({});
  const fetchOffer = useCallback(async () => {
    const [o, v] = await Promise.all([egvoxApi<OfferDetail>('/recruitment/offers/' + offerId), egvoxApi<{ items: Version[] }>('/recruitment/offers/' + offerId + '/versions')]);
    return { o, v: v.items || [] };
  }, [offerId]);
  useEffect(() => { let active = true; void (async () => { try { const data = await fetchOffer(); if (active) { setOffer(data.o); setVersions(data.v); } } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat penawaran':'Unable to load offer'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id, fetchOffer]);
  const reload = async () => { const data = await fetchOffer(); setOffer(data.o); setVersions(data.v); };
  const act = async (path: string, body: unknown = {}, idem = false, success = '') => { setError(''); setNotice(''); try { await egvoxApi('/recruitment/offers/' + offerId + path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined }); if (success) setNotice(success); await reload(); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };

  if (loading) return <main className="mx-auto max-w-5xl p-6"><LoadingBlock /></main>;
  if (!offer) return <main className="mx-auto max-w-5xl p-6"><Notice error={error || (id?'Penawaran tidak ditemukan':'Offer not found')} /></main>;
  const v = offer.latest_version; const recruiter = offer.viewer_role === 'recruiter'; const t = v?.terms || {};
  const submitCounter = async (e: React.FormEvent) => { e.preventDefault(); const body: Record<string, unknown> = { reason: counter.reason };
    if (counter.gross) { const gross = toMinor(counter.gross, offer.currency); if (gross === null) { setError((id?'Jumlah tidak valid':'Invalid amount')); return; } body.freelancer_gross_minor = gross; }
    if (counter.milestones) { const ms = []; for (const line of lines(counter.milestones)) { const [title, due, amount] = line.split('|').map((x) => x.trim()); const minor = toMinor(amount || '', offer.currency); if (!title || minor === null) { setError('Milestones: "Title | YYYY-MM-DD | amount"'); return; } ms.push({ title, due_at: due ? new Date(due + 'T00:00:00Z').toISOString() : null, amount_minor: minor }); } body.milestones = ms; }
    if (counter.deadline) body.deadline = new Date(counter.deadline).toISOString(); if (counter.revisions) body.revision_limit = Number(counter.revisions);
    await act('/counteroffers', body, false, id ? 'Counteroffer terkirim sebagai versi baru.' : 'Counteroffer submitted as a new version.'); setMode(''); };
  return <main className="mx-auto max-w-6xl space-y-5 px-4 py-6 sm:px-6">
    <header className="flex flex-wrap items-start justify-between gap-3"><div><p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">{recruiter ? (id ? 'EgvoX · Workspace Vendor' : 'EgvoX · Vendor Workspace') : (id ? 'EgvoX · Kotak Masuk Rekrutmen' : 'EgvoX · Recruitment Inbox')}</p><h1 className="mt-1 text-2xl font-bold">{offer.project_title}</h1><p className="text-sm text-[var(--egvox-text-secondary)]">{offer.vendor_name} · v{offer.current_version}{offer.expires_at ? ' · ' + (id ? 'kedaluwarsa ' : 'expires ') + new Date(offer.expires_at).toLocaleString() : ''}</p></div><StatusPill value={offer.status} /></header>
    <Notice error={error} notice={notice} />
    {recruiter && offer.eligibility_checks?.[0]?.result === 'failed' && <div className="rounded-xl border border-amber-300 bg-amber-50 p-3 text-sm text-amber-900">{id ? 'Pengiriman terakhir diblokir (fail-closed): ' : 'Last send was blocked (fail-closed): '}{offer.eligibility_checks[0].reasons.join(', ')}</div>}
    <div className="grid gap-5 lg:grid-cols-3">
      <section className={card + ' lg:col-span-2'}><h2 className="font-bold">{id ? 'Ketentuan penawaran' : 'Offer terms'} · v{v?.version_number} ({v?.author_role})</h2>
        <p className="mt-2 whitespace-pre-wrap text-sm">{String(t.scope || '')}</p>
        <dl className="mt-3 grid gap-2 text-xs sm:grid-cols-2"><div><dt className="text-[var(--egvox-text-muted)]">{id ? 'Volume' : 'Volume'}</dt><dd>{String(t.volume)} {String(t.units)} · {String(t.price_basis)}</dd></div><div><dt className="text-[var(--egvox-text-muted)]">{id ? 'Tenggat' : 'Deadline'}</dt><dd>{t.deadline ? new Date(String(t.deadline)).toLocaleString() : '—'}</dd></div><div><dt className="text-[var(--egvox-text-muted)]">SLA</dt><dd>{String(t.sla_response_hours)}h · {id ? 'revisi' : 'revisions'} {String(t.revision_limit)}</dd></div><div><dt className="text-[var(--egvox-text-muted)]">{id ? 'Hak/lisensi' : 'Rights'}</dt><dd>{t.rights ? `${t.rights.license} · ${t.rights.territory} · ${t.rights.duration}` : '—'}</dd></div></dl>
        <h3 className="mt-4 text-sm font-semibold">{id?'Milestone':'Milestones'}</h3><ul className="mt-1 space-y-1 text-xs">{(t.milestones || []).map((m: { title: string; due_at: string | null; amount_minor: number }, i: number) => <li key={i} className="flex justify-between gap-2"><span>{m.title}{m.due_at ? ' · ' + new Date(m.due_at).toLocaleDateString() : ''}</span><span className="tabular-nums">{formatMinor(m.amount_minor, offer.currency, locale)}</span></li>)}</ul>
        <h3 className="mt-4 text-sm font-semibold">{id ? 'Kriteria penerimaan' : 'Acceptance criteria'}</h3><ul className="mt-1 list-disc pl-5 text-xs">{(t.acceptance_criteria || []).map((a: string) => <li key={a}>{a}</li>)}</ul>
      </section>
      <aside className="space-y-4"><div className={card}><h2 className="font-bold">{id ? 'Rincian biaya' : 'Fee disclosure'}</h2>{v && <div className="mt-2"><FeeWaterfall v={v} locale={locale} viewer={offer.viewer_role} /></div>}{recruiter && <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Dana direservasi' : 'Reserved'}: {formatMinor(offer.reserved_minor ?? 0, offer.currency, locale)}</p>}</div>
        <div className={card + ' space-y-2'}><h2 className="font-bold">{id ? 'Tindakan' : 'Actions'}</h2>
          {recruiter && offer.status === 'draft' && <><button className={primaryBtn + ' w-full'} onClick={() => void act('/send', {}, true, id ? 'Penawaran terkirim.' : 'Offer sent.')}>{id ? 'Kirim penawaran binding' : 'Send binding offer'}</button><button className={secondaryBtn + ' w-full'} onClick={() => setMode(mode === 'revise' ? '' : 'revise')}>{id ? 'Revisi (versi baru)' : 'Revise (new version)'}</button></>}
          {recruiter && offer.status === 'countered' && <><button className={primaryBtn + ' w-full'} onClick={() => void act('/accept', {}, true, id ? 'Counteroffer diterima.' : 'Counteroffer accepted.')}>{id ? 'Terima counteroffer' : 'Accept counteroffer'}</button><button className={secondaryBtn + ' w-full'} onClick={() => setMode(mode === 'revise' ? '' : 'revise')}>{id ? 'Ajukan versi baru' : 'Propose new version'}</button></>}
          {recruiter && ['draft', 'sent', 'viewed', 'countered'].includes(offer.status) && <button className={secondaryBtn + ' w-full'} onClick={() => void act('/withdraw', { reason: 'Withdrawn by recruiter' }, false, id ? 'Penawaran ditarik.' : 'Offer withdrawn.')}>{id ? 'Tarik penawaran' : 'Withdraw offer'}</button>}
          {!recruiter && ['sent', 'viewed'].includes(offer.status) && <><button className={primaryBtn + ' w-full'} onClick={() => void act('/accept', {}, true, id ? 'Penawaran diterima. Konfirmasi perjanjian.' : 'Offer accepted. Confirm the agreement.')}>{id ? 'Terima penawaran' : 'Accept offer'}</button><button className={secondaryBtn + ' w-full'} onClick={() => setMode(mode === 'counter' ? '' : 'counter')}>{id ? 'Ajukan counteroffer' : 'Submit counteroffer'}</button><button className={secondaryBtn + ' w-full'} onClick={() => void act('/reject', { reason: 'Declined by freelancer' }, false, id ? 'Penawaran ditolak.' : 'Offer rejected.')}>{id ? 'Tolak' : 'Reject'}</button></>}
          {offer.agreement && <Link href={'/agreements/' + offer.agreement.id} className={primaryBtn + ' block w-full text-center'}>{id ? 'Buka perjanjian' : 'Open agreement'}</Link>}
          <p className="text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Tidak ada chat. Gunakan counteroffer atau klarifikasi terstruktur.' : 'No chat. Use structured counteroffers or clarifications.'}</p>
        </div></aside>
    </div>
    {mode === 'revise' && <section className={card}><h2 className="font-bold">{id ? 'Versi baru penawaran' : 'New offer version'}</h2><OfferTermsForm withReason currency={offer.currency} submitLabel={id ? 'Simpan versi baru' : 'Save new version'} onSubmit={async (terms, reason) => { await egvoxApi('/recruitment/offers/' + offerId + '/revise', { method: 'POST', body: JSON.stringify({ terms, reason }) }); setMode(''); setNotice(id ? 'Versi baru disimpan sebagai draft.' : 'New version saved as draft.'); await reload(); }} /></section>}
    {mode === 'counter' && <section className={card}><h2 className="font-bold">{id?'Counteroffer':'Counteroffer'}</h2><form onSubmit={submitCounter} className="mt-3 grid gap-3 md:grid-cols-2">
      <label className="text-xs font-semibold">{id ? 'Bruto baru (opsional)' : 'New gross (optional)'}<input value={counter.gross} onChange={(e) => setCounter({ ...counter, gross: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">{id ? 'Deadline baru (opsional)' : 'New deadline (optional)'}<input type="datetime-local" value={counter.deadline} onChange={(e) => setCounter({ ...counter, deadline: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold md:col-span-2">{id ? 'Milestone baru (wajib jika bruto berubah)' : 'New milestones (required if gross changes)'}<textarea value={counter.milestones} onChange={(e) => setCounter({ ...counter, milestones: e.target.value })} className={input + ' min-h-16'} /></label>
      <label className="text-xs font-semibold">{id ? 'Batas revisi baru' : 'New revision limit'}<input type="number" min={0} value={counter.revisions} onChange={(e) => setCounter({ ...counter, revisions: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">{id ? 'Alasan' : 'Reason'}<input required minLength={5} value={counter.reason} onChange={(e) => setCounter({ ...counter, reason: e.target.value })} className={input} /></label>
      <div className="md:col-span-2"><button className={primaryBtn}>{id ? 'Kirim counteroffer' : 'Submit counteroffer'}</button></div></form></section>}
    <section className={card}><h2 className="font-bold">{id ? 'Klarifikasi terstruktur' : 'Structured clarifications'}</h2>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{offer.clarifications.map((c) => <div key={c.id} className="py-2 text-sm"><p><StatusPill value={c.topic} /> <span className="ml-1">{c.question}</span></p>{c.answer ? <p className="mt-1 text-[var(--egvox-text-secondary)]">→ {c.answer}</p> : c.asked_role !== offer.viewer_role && <div className="mt-2 flex gap-2"><input value={answers[c.id] || ''} onChange={(e) => setAnswers({ ...answers, [c.id]: e.target.value })} aria-label={id ? 'Jawaban' : 'Answer'} className="min-w-0 flex-1 rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-xs" /><button className={secondaryBtn} onClick={async () => { try { await egvoxApi('/recruitment/clarifications/' + c.id + '/answer', { method: 'POST', body: JSON.stringify({ answer: answers[c.id] || '' }) }); await reload(); } catch (e) { setError(errorText(e, (id?'Gagal menjawab':'Answer failed'))); } }}>{id ? 'Jawab' : 'Answer'}</button></div>}</div>)}</div>
      {['sent', 'viewed', 'countered'].includes(offer.status) && <form className="mt-3 flex flex-wrap gap-2" onSubmit={async (e) => { e.preventDefault(); await act('/clarifications', clar); setClar({ ...clar, question: '' }); }}><select value={clar.topic} onChange={(e) => setClar({ ...clar, topic: e.target.value })} className="rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-xs">{['scope', 'specification', 'deadline', 'acceptance_criteria', 'rights', 'milestones', 'data_security', 'other'].map((x) => <option key={x}>{x}</option>)}</select><input required minLength={5} value={clar.question} onChange={(e) => setClar({ ...clar, question: e.target.value })} aria-label={id ? 'Pertanyaan' : 'Question'} className="min-w-0 flex-1 rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-xs" /><button className={secondaryBtn}>{id ? 'Ajukan klarifikasi' : 'Request clarification'}</button></form>}
    </section>
    <section className={card}><h2 className="font-bold">{id ? 'Riwayat versi (immutable)' : 'Version history (immutable)'}</h2>{versions.map((x) => <details key={x.version_number} className="border-b py-2 text-sm"><summary className="cursor-pointer">v{x.version_number} · {x.author_role} · {x.action} · {new Date(x.created_at).toLocaleString()}{x.changed_fields.length ? ' · ' + x.changed_fields.join(', ') : ''}</summary>{x.reason && <p className="mt-1 text-xs">{x.reason}</p>}<div className="mt-2"><FeeWaterfall v={x} locale={locale} viewer={offer.viewer_role} /></div></details>)}</section>
  </main>;
};

// ------------------------------------------------------------------------------------------- freelancer inbox
export const FreelancerRecruitmentInboxView: React.FC = () => {
  const { locale, id } = useLocale();
  const [items, setItems] = useState<Offer[]>([]); const [loading, setLoading] = useState(true); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const r = await egvoxApi<{ items: Offer[] }>('/recruitment/inbox'); if (active) setItems(r.items || []); } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat inbox':'Unable to load inbox'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id]);
  return <main className="mx-auto max-w-5xl space-y-5 px-4 py-8 sm:px-6"><header><h1 className="text-2xl font-bold">{id ? 'Kotak Masuk Rekrutmen' : 'Recruitment Inbox'}</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Penawaran privat dari Vendor terverifikasi. Harga hanya terlihat oleh Anda dan perekrut.' : 'Private offers from verified Vendors. Pricing is visible only to you and the recruiter.'}</p></header>
    <Notice error={error} />{loading ? <LoadingBlock /> : items.map((o) => <Link key={o.id} href={'/freelancer/offers/' + o.id} className={card + ' block'}><div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{o.project_title}</span><StatusPill value={o.status} /></div><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{o.vendor_name} · v{o.current_version}{o.latest_version ? ' · ' + (id ? 'neto ' : 'net ') + formatMinor(o.latest_version.freelancer_net_minor, o.currency, locale) : ''}</p></Link>)}
    {!loading && !items.length && <p className="rounded-xl border p-6 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada penawaran privat.' : 'No private offers yet.'}</p>}</main>;
};

// ------------------------------------------------------------------------------------------- agreement
type Agreement = { id: string; offer_id: string; offer_version: number; status: string; terms_sha256: string; signature_method: string; recruiter_confirmed_at: string | null; freelancer_confirmed_at: string | null; work_order_id: string | null; terms: Record<string, any>; fees: FeeVersion; viewer_role: 'recruiter' | 'freelancer' };
export const AgreementView: React.FC<{ agreementId: string }> = ({ agreementId }) => {
  const { locale, id } = useLocale();
  const [a, setA] = useState<Agreement | null>(null); const [error, setError] = useState(''); const [loading, setLoading] = useState(true);
  const fetchAgreement = useCallback(() => egvoxApi<Agreement>('/agreements/' + agreementId), [agreementId]);
  useEffect(() => { let active = true; void (async () => { try { const r = await fetchAgreement(); if (active) setA(r); } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat perjanjian':'Unable to load agreement'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id, fetchAgreement]);
  if (loading) return <main className="mx-auto max-w-4xl p-6"><LoadingBlock /></main>;
  if (!a) return <main className="mx-auto max-w-4xl p-6"><Notice error={error || (id?'Perjanjian tidak ditemukan':'Agreement not found')} /></main>;
  const mine = a.viewer_role === 'freelancer' ? a.freelancer_confirmed_at : a.recruiter_confirmed_at;
  return <main className="mx-auto max-w-4xl space-y-5 px-4 py-8 sm:px-6"><header className="flex flex-wrap items-center justify-between gap-2"><h1 className="text-2xl font-bold">{id ? 'Perjanjian' : 'Agreement'}</h1><StatusPill value={a.status} /></header><Notice error={error} />
    <section className={card}><p className="text-sm">{id ? 'Versi penawaran yang diterima' : 'Accepted offer version'}: v{a.offer_version} · {id ? 'metode' : 'method'}: {a.signature_method.replaceAll('_', ' ')}</p><p className="mt-1 break-all font-mono text-[11px] text-[var(--egvox-text-muted)]">SHA-256 {a.terms_sha256}</p><p className="mt-3 whitespace-pre-wrap text-sm">{String(a.terms.scope || '')}</p><div className="mt-3"><FeeWaterfall v={a.fees} locale={locale} viewer={a.viewer_role} /></div>
      <p className="mt-3 text-xs">{id ? 'Perekrut' : 'Recruiter'}: {a.recruiter_confirmed_at ? new Date(a.recruiter_confirmed_at).toLocaleString() : (id ? 'menunggu' : 'pending')} · Freelancer: {a.freelancer_confirmed_at ? new Date(a.freelancer_confirmed_at).toLocaleString() : (id ? 'menunggu' : 'pending')}</p>
      {a.status === 'signature_pending' && !mine && <button className={primaryBtn + ' mt-4'} onClick={async () => { setError(''); try { await egvoxApi('/agreements/' + a.id + '/confirm', { method: 'POST', body: '{}', headers: { 'Idempotency-Key': idempotencyKey() } }); setA(await fetchAgreement()); } catch (e) { setError(errorText(e, (id?'Konfirmasi gagal':'Confirmation failed'))); } }}>{id ? 'Saya menyetujui ketentuan ini' : 'I confirm these terms'}</button>}
      {a.work_order_id && <Link href={'/work-orders/' + a.work_order_id} className={primaryBtn + ' mt-4 inline-block'}>{id ? 'Buka Work Order' : 'Open Work Order'}</Link>}
      <p className="mt-3 text-[11px] text-[var(--egvox-text-muted)]">{id ? 'Penyedia e-signature belum diputuskan (PRD §32); konfirmasi kedua pihak dicatat dengan hash ketentuan.' : 'An e-signature provider is an open decision (PRD §32); both confirmations are recorded against the terms hash.'}</p></section></main>;
};

// ------------------------------------------------------------------------------------------- work orders
type WorkOrderRow = { id: string; code: string; status: string; current_terms_version: number; currency: string; created_at: string; project_title: string; vendor_name: string; freelancer_handle: string | null };
type WorkOrderDetail = WorkOrderRow & { viewer_role: 'recruiter' | 'freelancer'; funding_notice: string; milestones: { id: string; sequence: number; title: string; due_at: string | null; amount_minor: number; currency: string }[];
  terms_versions: { version_number: number; source: string; created_at: string; terms: Record<string, any> }[]; change_requests: { id: string; requested_role: string; change_type: string; proposed_terms: Record<string, unknown>; reason: string; status: string; increases_commitment: boolean; decision_reason: string | null }[] };

export const WorkOrdersListView: React.FC<{ persona: 'vendor' | 'freelancer' }> = ({ persona }) => {
  const { id } = useLocale();
  const [items, setItems] = useState<WorkOrderRow[]>([]); const [loading, setLoading] = useState(true); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { let path = '/work-orders'; if (persona === 'vendor') { const vendor = await activeVendorOrg(); if (!vendor) { if (active) setItems([]); return; } path += '?organization_id=' + vendor.id; } const r = await egvoxApi<{ items: WorkOrderRow[] }>(path); if (active) setItems(r.items || []); } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat Work Order':'Unable to load Work Orders'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id, persona]);
  return <main className="mx-auto max-w-5xl space-y-5 px-4 py-8 sm:px-6"><header><h1 className="text-2xl font-bold">Work Orders</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Work Order dibuat dari perjanjian yang disetujui kedua pihak dan tidak dapat diubah tanpa Change Request.' : 'Work Orders are created from agreements confirmed by both parties and change only through Change Requests.'}</p></header>
    <Notice error={error} />{loading ? <LoadingBlock /> : items.map((w) => <Link key={w.id} href={'/work-orders/' + w.id} className={card + ' block'}><div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{w.code} · {w.project_title}</span><StatusPill value={w.status} /></div><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{persona === 'vendor' ? w.freelancer_handle : w.vendor_name} · {id ? 'ketentuan' : 'terms'} v{w.current_terms_version}</p></Link>)}
    {!loading && !items.length && <p className="rounded-xl border p-6 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada Work Order.' : 'No Work Orders yet.'}</p>}</main>;
};

export const WorkOrderDetailView: React.FC<{ workOrderId: string }> = ({ workOrderId }) => {
  const { locale, id } = useLocale();
  const [w, setW] = useState<WorkOrderDetail | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [loading, setLoading] = useState(true);
  const [cr, setCr] = useState({ change_type: 'deadline', deadline: '', scope: '', reason: '' });
  const fetchWo = useCallback(() => egvoxApi<WorkOrderDetail>('/work-orders/' + workOrderId), [workOrderId]);
  useEffect(() => { let active = true; void (async () => { try { const r = await fetchWo(); if (active) setW(r); } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat Work Order':'Unable to load Work Order'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id, fetchWo]);
  if (loading) return <main className="mx-auto max-w-5xl p-6"><LoadingBlock /></main>;
  if (!w) return <main className="mx-auto max-w-5xl p-6"><Notice error={error || (id?'Work Order tidak ditemukan':'Work Order not found')} /></main>;
  const current = w.terms_versions.find((t) => t.version_number === w.current_terms_version)?.terms || {};
  const decide = async (changeId: string, decision: string) => { setError(''); try { await egvoxApi('/change-requests/' + changeId + '/decide', { method: 'POST', body: JSON.stringify({ decision, reason: '' }), headers: { 'Idempotency-Key': idempotencyKey() } }); setW(await fetchWo()); } catch (e) { setError(errorText(e, (id?'Keputusan gagal':'Decision failed'))); } };
  return <main className="mx-auto max-w-5xl space-y-5 px-4 py-8 sm:px-6"><header className="flex flex-wrap items-center justify-between gap-2"><div><h1 className="text-2xl font-bold">{w.code}</h1><p className="text-sm text-[var(--egvox-text-secondary)]">{w.project_title} · {w.vendor_name}{w.freelancer_handle ? ' · ' + w.freelancer_handle : ''}</p></div><StatusPill value={w.status} /></header>
    <Notice error={error} notice={notice} /><p className="rounded-xl border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900">{w.funding_notice}</p>
    <section className={card}><h2 className="font-bold">{id ? 'Ketentuan aktif' : 'Current terms'} · v{w.current_terms_version}</h2><p className="mt-2 whitespace-pre-wrap text-sm">{String(current.scope || '')}</p><p className="mt-2 text-xs">Deadline: {current.deadline ? new Date(String(current.deadline)).toLocaleString() : '—'}</p>
      <h3 className="mt-3 text-sm font-semibold">{id?'Milestone':'Milestones'}</h3><ul className="mt-1 space-y-1 text-xs">{w.milestones.map((m) => <li key={m.id} className="flex justify-between gap-2"><span>{m.sequence}. {m.title}{m.due_at ? ' · ' + new Date(m.due_at).toLocaleDateString() : ''}</span><span className="tabular-nums">{formatMinor(m.amount_minor, m.currency, locale)}</span></li>)}</ul></section>
    <section className={card}><h2 className="font-bold">{id?'Permintaan Perubahan':'Change Requests'}</h2>
      <div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{w.change_requests.map((c) => <div key={c.id} className="py-2 text-sm"><p><StatusPill value={c.status} /> <strong className="ml-1">{c.change_type}</strong> · {c.requested_role}{c.increases_commitment ? ' · ' + (id ? 'menambah komitmen' : 'increases commitment') : ''}</p><p className="mt-1 text-xs">{c.reason}</p>
        {c.status === 'proposed' && <div className="mt-2 flex gap-2">{c.requested_role !== w.viewer_role ? <><button className={secondaryBtn} onClick={() => void decide(c.id, 'accept')}>{id ? 'Setujui' : 'Accept'}</button><button className={secondaryBtn} onClick={() => void decide(c.id, 'reject')}>{id ? 'Tolak' : 'Reject'}</button></> : <button className={secondaryBtn} onClick={() => void decide(c.id, 'withdraw')}>{id ? 'Tarik' : 'Withdraw'}</button>}</div>}</div>)}</div>
      {w.status !== 'canceled' && <form className="mt-3 grid gap-3 md:grid-cols-2" onSubmit={async (e) => { e.preventDefault(); setError(''); const body: Record<string, unknown> = { change_type: cr.change_type, reason: cr.reason }; if (cr.change_type === 'deadline') body.deadline = cr.deadline ? new Date(cr.deadline).toISOString() : undefined; if (cr.change_type === 'scope') body.scope = cr.scope; try { await egvoxApi('/work-orders/' + w.id + '/change-requests', { method: 'POST', body: JSON.stringify(body) }); setNotice(id ? 'Change Request diajukan.' : 'Change Request proposed.'); setW(await fetchWo()); } catch (err) { setError(errorText(err, (id?'Permintaan perubahan gagal':'Change Request failed'))); } }}>
        <label className="text-xs font-semibold">{id ? 'Jenis perubahan' : 'Change type'}<select value={cr.change_type} onChange={(e) => setCr({ ...cr, change_type: e.target.value })} className={input}><option value="deadline">{id ? 'tenggat' : 'deadline'}</option><option value="scope">{id ? 'lingkup' : 'scope'}</option></select></label>
        {cr.change_type === 'deadline' ? <label className="text-xs font-semibold">{id ? 'Deadline baru' : 'New deadline'}<input required type="datetime-local" value={cr.deadline} onChange={(e) => setCr({ ...cr, deadline: e.target.value })} className={input} /></label> : <label className="text-xs font-semibold">{id ? 'Scope baru' : 'New scope'}<input required minLength={20} value={cr.scope} onChange={(e) => setCr({ ...cr, scope: e.target.value })} className={input} /></label>}
        <label className="text-xs font-semibold md:col-span-2">{id ? 'Alasan' : 'Reason'}<input required minLength={5} value={cr.reason} onChange={(e) => setCr({ ...cr, reason: e.target.value })} className={input} /></label>
        <div><button className={primaryBtn}>{id ? 'Ajukan Change Request' : 'Propose Change Request'}</button></div></form>}
    </section>
    <div id="capture"><WorkOrderCaptureSection workOrderId={w.id} /></div>
    <div id="media"><WorkOrderMediaSection workOrderId={w.id} workOrderStatus={w.status} /></div>
    <div id="qa"><WorkOrderQaSection workOrderId={w.id} /></div>
    <section className={card}><h2 className="font-bold">{id ? 'Versi ketentuan' : 'Terms versions'}</h2><ul className="mt-2 text-xs">{w.terms_versions.map((t) => <li key={t.version_number}>v{t.version_number} · {t.source} · {new Date(t.created_at).toLocaleString()}</li>)}</ul></section></main>;
};

// ------------------------------------------------------------------------------------------- freelancer applications
type MyApplication = { id: string; project_id: string; status: string; capability_summary: string; vendor_reason: string | null; created_at: string; project_title: string; project_slug: string; vendor_name: string };
export const FreelancerApplicationsView: React.FC = () => {
  const { id } = useLocale();
  const [items, setItems] = useState<MyApplication[]>([]); const [loading, setLoading] = useState(true); const [error, setError] = useState('');
  const fetchApps = useCallback(async () => (await egvoxApi<{ items: MyApplication[] }>('/freelancer/project-applications')).items || [], []);
  useEffect(() => { let active = true; void (async () => { try { const r = await fetchApps(); if (active) setItems(r); } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat lamaran':'Unable to load applications'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [id, fetchApps]);
  const withdraw = async (appId: string) => { if (!window.confirm(id ? 'Tarik aplikasi ini?' : 'Withdraw this application?')) return; try { await egvoxApi('/applications/' + appId + '/withdraw', { method: 'POST', body: '{}' }); setItems(await fetchApps()); } catch (e) { setError(errorText(e, (id?'Penarikan gagal':'Withdraw failed'))); } };
  return <main className="mx-auto max-w-5xl space-y-5 px-4 py-8 sm:px-6"><header><h1 className="text-2xl font-bold">{id ? 'Pengajuan Minat Saya' : 'My Applications'}</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Aplikasi tanpa harga ke project Vendor.' : 'Price-free applications to Vendor projects.'}</p></header>
    <Notice error={error} />{loading ? <LoadingBlock /> : items.map((a) => <article key={a.id} className={card}><div className="flex flex-wrap items-center justify-between gap-2"><Link href={'/marketplace/projects/' + a.project_slug} className="font-semibold">{a.project_title}</Link><StatusPill value={a.status} /></div><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{a.vendor_name} · {new Date(a.created_at).toLocaleDateString()}</p>{a.vendor_reason && <p className="mt-2 text-xs">{a.vendor_reason}</p>}{['submitted', 'viewed', 'shortlisted', 'screening_invited', 'qualified'].includes(a.status) && <button className={secondaryBtn + ' mt-3'} onClick={() => void withdraw(a.id)}>{id ? 'Tarik aplikasi' : 'Withdraw'}</button>}</article>)}
    {!loading && !items.length && <p className="rounded-xl border p-6 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada aplikasi. ' : 'No applications yet. '}<Link href="/marketplace/projects" className="font-semibold text-[#027F86]">{id ? 'Jelajahi project' : 'Browse projects'}</Link></p>}</main>;
};
