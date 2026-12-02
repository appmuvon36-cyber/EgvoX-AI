'use client';
// Phase 17 — Operations oversight in the existing Web PWA visual language: cross-organization Work Orders and projects
// (read-only), the audit log viewer and operational reports. Every figure comes from the FastAPI oversight endpoints.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, formatMinor, input, LoadingBlock, Notice, secondaryBtn, StatusPill } from './recruitment-ui';

const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const when = (v: string | null | undefined, locale: string) => (v ? new Date(v).toLocaleString(locale === 'id' ? 'id-ID' : 'en-US') : '—');

type WorkOrderRow = { id: string; code: string; status: string; currency: string; created_at: string; organization_name: string; freelancer_handle: string | null; project_title: string | null;
  official_production: boolean; value_minor: number; funding_status: string | null; open_disputes: number };
type WorkOrderDetail = { work_order: WorkOrderRow & { project_slug: string | null; current_terms_version: number };
  offer: { offer_type: string; status: string; current_version: number; sent_at: string | null; decided_at: string | null } | null;
  milestones: { sequence: number; title: string; due_at: string; amount_minor: number; status: string; terms_version: number }[];
  funding: { status: string; amount_minor: number; currency: string; provider: string; created_at: string }[]; qa: { reviews: number; finalized: number; open: number };
  disputes: { id: string; category: string; status: string; created_at: string }[]; audit: { id: number; action: string; created_at: string; request_id: string | null }[] };

const WorkOrderDetailPanel: React.FC<{ id: string }> = ({ id: woId }) => {
  const { t, locale } = useT(); const [d, setD] = useState<WorkOrderDetail | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const r = await egvoxApi<WorkOrderDetail>(`/admin/oversight/work-orders/${woId}`); if (active) setD(r); }
    catch (e) { if (active) setError(errorText(e, t('Unable to load the Work Order', 'Tidak dapat memuat Work Order'))); } })(); return () => { active = false; }; }, [woId, t]);
  if (error) return <Notice error={error} />; if (!d) return <LoadingBlock />;
  const cur = d.work_order.currency;
  return <div className="mt-3 grid gap-3 border-t pt-3 text-xs sm:grid-cols-2">
    <div><p className="font-semibold">{t('Offer', 'Penawaran')}</p>{d.offer ? <p>{d.offer.offer_type} · v{d.offer.current_version} · <StatusPill value={d.offer.status} /></p> : <p>—</p>}
      <p className="mt-2 font-semibold">{t('Milestones (current terms)', 'Milestone (ketentuan berlaku)')}</p>
      <ul>{d.milestones.filter((m) => m.terms_version === d.work_order.current_terms_version).map((m) => <li key={m.sequence}>{m.sequence}. {m.title} · {formatMinor(m.amount_minor, cur, locale)} · {when(m.due_at, locale)}</li>)}</ul></div>
    <div><p className="font-semibold">{t('Funding', 'Pendanaan')}</p>{d.funding.length ? <ul>{d.funding.map((f, i) => <li key={i}>{formatMinor(f.amount_minor, f.currency, locale)} · {f.provider} · <StatusPill value={f.status} /></li>)}</ul> : <p>{t('No funding reservation.', 'Belum ada reservasi dana.')}</p>}
      <p className="mt-2 font-semibold">QA</p><p>{t(`${d.qa.reviews} batches · ${d.qa.open} open · ${d.qa.finalized} finalized`, `${d.qa.reviews} batch · ${d.qa.open} terbuka · ${d.qa.finalized} final`)}</p>
      <p className="mt-2 font-semibold">{t('Disputes', 'Sengketa')}</p>{d.disputes.length ? <ul>{d.disputes.map((x) => <li key={x.id}>{x.category} · <StatusPill value={x.status} /></li>)}</ul> : <p>{t('None', 'Tidak ada')}</p>}</div>
    {d.audit.length ? <div className="sm:col-span-2"><p className="font-semibold">{t('Recent audit events', 'Peristiwa audit terbaru')}</p>
      <ul className="font-mono">{d.audit.slice(0, 10).map((a) => <li key={a.id}>{when(a.created_at, locale)} · {a.action}{a.request_id ? ` · ${a.request_id}` : ''}</li>)}</ul></div> : null}</div>;
};

/** Cross-organization Work Order oversight (read-only). */
export const WorkOrderOversight: React.FC = () => {
  const { t, locale } = useT();
  const [status, setStatus] = useState(''); const [q, setQ] = useState(''); const [items, setItems] = useState<WorkOrderRow[] | null>(null);
  const [next, setNext] = useState<string | null>(null); const [error, setError] = useState(''); const [open, setOpen] = useState<string | null>(null);
  const fetchPage = useCallback(async (before?: string) => { const p = new URLSearchParams({ limit: '50' }); if (status) p.set('status', status); if (q.trim()) p.set('q', q.trim()); if (before) p.set('before', before);
    return egvoxApi<{ items: WorkOrderRow[]; next_before: string | null }>(`/admin/oversight/work-orders?${p}`); }, [status, q]);
  useEffect(() => { let active = true; void (async () => { try { const r = await fetchPage(); if (active) { setItems(r.items); setNext(r.next_before); setError(''); } }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load Work Orders', 'Tidak dapat memuat Work Order'))); setItems([]); } } })(); return () => { active = false; }; }, [fetchPage, t]);
  const more = async () => { if (!next) return; try { const r = await fetchPage(next); setItems((x) => [...(x || []), ...r.items]); setNext(r.next_before); } catch (e) { setError(errorText(e, t('Unable to load more', 'Tidak dapat memuat lagi'))); } };
  return <section className={card}><div className="flex flex-wrap items-end justify-between gap-2"><div><h2 className="font-bold">{t('Work Order oversight', 'Pengawasan Work Order')}</h2>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t('All organizations, read-only. Freelancers are shown by public handle.', 'Semua organisasi, hanya baca. Freelancer ditampilkan dengan handle publik.')}</p></div>
    <div className="flex gap-2"><select className={input} value={status} onChange={(e) => setStatus(e.target.value)}><option value="">{t('All statuses', 'Semua status')}</option>
      {['funding_pending', 'funding_confirmed', 'active', 'canceled'].map((s) => <option key={s} value={s}>{s}</option>)}</select>
      <input className={input} placeholder={t('Code, organization, handle or project', 'Kode, organisasi, handle, atau project')} value={q} onChange={(e) => setQ(e.target.value)} /></div></div>
    <Notice error={error} />
    {!items ? <LoadingBlock /> : !items.length ? <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No Work Orders match.', 'Tidak ada Work Order yang cocok.')}</p>
      : <ul className="mt-3 divide-y text-sm">{items.map((w) => <li key={w.id} className="py-3">
        <button className="flex w-full flex-wrap items-center justify-between gap-2 text-left" onClick={() => setOpen(open === w.id ? null : w.id)}>
          <span><b>{w.code}</b> · {w.organization_name} · {w.freelancer_handle ?? '—'}{w.official_production ? ` · ${t('Official production', 'Produksi Official')}` : ''}
            <span className="block text-xs text-[var(--egvox-text-muted)]">{w.project_title ?? '—'} · {when(w.created_at, locale)}</span></span>
          <span className="flex items-center gap-2 tabular-nums">{formatMinor(w.value_minor, w.currency, locale)}{w.funding_status ? <StatusPill value={w.funding_status} /> : null}<StatusPill value={w.status} />
            {w.open_disputes ? <span className="text-xs text-red-600">{t(`${w.open_disputes} dispute(s)`, `${w.open_disputes} sengketa`)}</span> : null}</span></button>
        {open === w.id ? <WorkOrderDetailPanel id={w.id} /> : null}</li>)}</ul>}
    {next ? <button className={secondaryBtn + ' mt-3'} onClick={() => void more()}>{t('Load more', 'Muat lagi')}</button> : null}</section>;
};

type CatalogProject = { id: string; slug: string; title: string; status: string; organization_name: string; created_at: string; official_production: boolean; applications: number; offers: number; work_orders: number; active_work_orders: number };
type OfficialProject = { id: string; code: string; title: string; status: string; currency: string; budget_minor: number; organization_name: string; operating_organization_name: string | null;
  milestones: number; milestones_accepted: number; engagements: number; overdue_invoices: number; created_at: string };

/** Cross-organization project oversight: vendor catalog projects and Official Projects. */
export const ProjectOversight: React.FC = () => {
  const { t, locale } = useT();
  const [kind, setKind] = useState<'catalog' | 'official'>('catalog'); const [q, setQ] = useState('');
  const [items, setItems] = useState<(CatalogProject | OfficialProject)[] | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const p = new URLSearchParams({ kind }); if (q.trim()) p.set('q', q.trim());
    const r = await egvoxApi<{ items: (CatalogProject | OfficialProject)[] }>(`/admin/oversight/projects?${p}`); if (active) { setItems(r.items); setError(''); } }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load projects', 'Tidak dapat memuat project'))); setItems([]); } } })(); return () => { active = false; }; }, [kind, q, t]);
  return <section className={card}><div className="flex flex-wrap items-end justify-between gap-2"><h2 className="font-bold">{t('Project oversight', 'Pengawasan project')}</h2>
    <div className="flex gap-2"><select className={input} value={kind} onChange={(e) => { setItems(null); setKind(e.target.value as typeof kind); }}>
      <option value="catalog">{t('Vendor catalog projects', 'Project katalog vendor')}</option><option value="official">{t('Official Projects', 'Official Project')}</option></select>
      <input className={input} placeholder={t('Search', 'Cari')} value={q} onChange={(e) => setQ(e.target.value)} /></div></div>
    <Notice error={error} />
    {!items ? <LoadingBlock /> : !items.length ? <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No projects match.', 'Tidak ada project yang cocok.')}</p>
      : <ul className="mt-3 divide-y text-sm">{items.map((p) => 'code' in p
        ? <li key={p.id} className="flex flex-wrap items-center justify-between gap-2 py-3"><span><b>{p.code}</b> · {p.title}<span className="block text-xs text-[var(--egvox-text-muted)]">{p.organization_name} · {t('operated by', 'dioperasikan')} {p.operating_organization_name ?? '—'}</span></span>
          <span className="flex items-center gap-2 text-xs tabular-nums">{formatMinor(p.budget_minor, p.currency, locale)} · {t(`gates ${p.milestones_accepted}/${p.milestones}`, `gate ${p.milestones_accepted}/${p.milestones}`)} · {t(`${p.engagements} engagements`, `${p.engagements} engagement`)}
            {p.overdue_invoices ? <span className="text-red-600">{t(`${p.overdue_invoices} overdue invoice(s)`, `${p.overdue_invoices} invoice terlambat`)}</span> : null}<StatusPill value={p.status} /></span></li>
        : <li key={p.id} className="flex flex-wrap items-center justify-between gap-2 py-3"><span><b>{p.title}</b><span className="block text-xs text-[var(--egvox-text-muted)]">{p.organization_name} · {when(p.created_at, locale)}</span></span>
          <span className="flex items-center gap-2 text-xs tabular-nums">{t(`${p.applications} applications · ${p.offers} offers · ${p.active_work_orders}/${p.work_orders} active Work Orders`, `${p.applications} lamaran · ${p.offers} penawaran · ${p.active_work_orders}/${p.work_orders} Work Order aktif`)}<StatusPill value={p.status} /></span></li>)}</ul>}</section>;
};

type AuditItem = { id: number; action: string; target_type: string; target_id: string | null; actor_user_id: string | null; actor_name: string | null; request_id: string | null; metadata: Record<string, unknown>; created_at: string };
/** Searchable audit log viewer (keyset pagination). */
export const AuditLogViewer: React.FC = () => {
  const { t, locale } = useT();
  const [f, setF] = useState({ action: '', target_type: '', target_id: '', actor_user_id: '', request_id: '', from: '', to: '' });
  const [applied, setApplied] = useState(f); const [items, setItems] = useState<AuditItem[] | null>(null); const [next, setNext] = useState<number | null>(null);
  const [facets, setFacets] = useState<{ target_types: string[]; action_prefixes: string[] }>({ target_types: [], action_prefixes: [] }); const [error, setError] = useState('');
  const [open, setOpen] = useState<number | null>(null);
  const fetchPage = useCallback(async (before?: number) => { const p = new URLSearchParams({ limit: '50' });
    Object.entries(applied).forEach(([k, v]) => { if (v.trim()) p.set(k, k === 'from' || k === 'to' ? new Date(v).toISOString() : v.trim()); }); if (before) p.set('before_id', String(before));
    return egvoxApi<{ items: AuditItem[]; next_before_id: number | null; facets: typeof facets }>(`/admin/audit?${p}`); }, [applied]);
  useEffect(() => { let active = true; void (async () => { try { const r = await fetchPage(); if (active) { setItems(r.items); setNext(r.next_before_id); setFacets(r.facets); setError(''); } }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load the audit log', 'Tidak dapat memuat log audit'))); setItems([]); } } })(); return () => { active = false; }; }, [fetchPage, t]);
  const more = async () => { if (!next) return; try { const r = await fetchPage(next); setItems((x) => [...(x || []), ...r.items]); setNext(r.next_before_id); } catch (e) { setError(errorText(e, t('Unable to load more', 'Tidak dapat memuat lagi'))); } };
  const field = (k: keyof typeof f, label: string, type = 'text') => <label className="text-xs">{label}<input type={type} className={input} value={f[k]} onChange={(e) => setF({ ...f, [k]: e.target.value })} /></label>;
  return <section className={card}><h2 className="font-bold">{t('Audit log', 'Log audit')}</h2>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t('Append-only record of privileged actions. Filters match exactly; action matches by prefix.', 'Catatan append-only atas tindakan berwenang. Filter cocok persis; aksi dicocokkan berdasarkan awalan.')}</p>
    <form className="mt-3 grid gap-2 sm:grid-cols-4" onSubmit={(e) => { e.preventDefault(); setItems(null); setApplied(f); }}>
      <label className="text-xs">{t('Action prefix', 'Awalan aksi')}<input className={input} list="audit-prefixes" value={f.action} onChange={(e) => setF({ ...f, action: e.target.value })} />
        <datalist id="audit-prefixes">{facets.action_prefixes.map((p) => <option key={p} value={p + '.'} />)}</datalist></label>
      <label className="text-xs">{t('Target type', 'Tipe target')}<select className={input} value={f.target_type} onChange={(e) => setF({ ...f, target_type: e.target.value })}>
        <option value="">{t('Any', 'Semua')}</option>{facets.target_types.map((x) => <option key={x} value={x}>{x}</option>)}</select></label>
      {field('target_id', t('Target id', 'Id target'))}{field('actor_user_id', t('Actor id', 'Id aktor'))}{field('request_id', t('Request id', 'Id permintaan'))}
      {field('from', t('From', 'Dari'), 'datetime-local')}{field('to', t('To', 'Sampai'), 'datetime-local')}
      <div className="flex items-end"><button type="submit" className={secondaryBtn}>{t('Search', 'Cari')}</button></div></form>
    <Notice error={error} />
    {!items ? <LoadingBlock /> : !items.length ? <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No audit events match.', 'Tidak ada peristiwa audit yang cocok.')}</p>
      : <ul className="mt-3 divide-y text-xs">{items.map((a) => <li key={a.id} className="py-2"><button className="w-full text-left" onClick={() => setOpen(open === a.id ? null : a.id)}>
        <span className="font-mono">{when(a.created_at, locale)}</span> · <b>{a.action}</b> · {a.target_type}{a.target_id ? ` ${a.target_id.slice(0, 8)}…` : ''} · {a.actor_name ?? (a.actor_user_id ? a.actor_user_id.slice(0, 8) + '…' : t('system', 'sistem'))}</button>
        {open === a.id ? <pre className="mt-2 overflow-x-auto rounded-lg bg-[var(--egvox-bg-subtle)] p-2">{JSON.stringify({ target_id: a.target_id, actor_user_id: a.actor_user_id, request_id: a.request_id, metadata: a.metadata }, null, 2)}</pre> : null}</li>)}</ul>}
    {next ? <button className={secondaryBtn + ' mt-3'} onClick={() => void more()}>{t('Load older', 'Muat yang lebih lama')}</button> : null}</section>;
};

type Report = { from: string; to: string; generated_at: string;
  verification: { backlog: number; oldest_waiting_hours: number | null; decided_in_window: number; median_decision_hours: number | null };
  moderation: { freelancer_profiles_waiting: number; service_listings_waiting: number; project_listings_waiting: number; project_median_decision_hours: number | null; listing_median_decision_hours: number | null };
  qa: { reviews_open: number; decisions_in_window: Record<string, number>; reviews_finalized_in_window: number };
  work_orders: { by_status: Record<string, number>; created_in_window: number; disputes_open: number; disputes_resolved_in_window: number };
  payouts: Record<string, { paid_minor: number; pending_minor: number; failed_in_window: number }>;
  enterprise_invoices: Record<string, { issued_in_window_minor: number; paid_in_window_minor: number; outstanding_minor: number; overdue_count: number; credited_in_window_minor: number; bank_settlements_awaiting_approval: number }>;
  rights_privacy: { rights_declarations_awaiting_review: number; rights_reviewed_in_window: number; dsr_open: number; dsr_overdue: number; dsr_closed_in_window: number; legal_holds_active: number } };

const Metric: React.FC<{ label: string; value: React.ReactNode }> = ({ label, value }) => <div className="rounded-xl border p-3"><p className="text-xs text-[var(--egvox-text-muted)]">{label}</p><p className="mt-1 font-bold tabular-nums">{value}</p></div>;

/** Operational reports computed from stored records; no estimates. */
export const OperationsReport: React.FC = () => {
  const { t, locale } = useT();
  const [days, setDays] = useState(30); const [r, setR] = useState<Report | null>(null); const [error, setError] = useState('');
  const range = useMemo(() => { const to = new Date(); const from = new Date(to.getTime() - days * 86400000); return { from: from.toISOString(), to: to.toISOString() }; }, [days]);
  useEffect(() => { let active = true; void (async () => { try { const x = await egvoxApi<Report>(`/admin/reports/operations?${new URLSearchParams(range)}`); if (active) { setR(x); setError(''); } }
    catch (e) { if (active) setError(errorText(e, t('Unable to load the report', 'Tidak dapat memuat laporan'))); } })(); return () => { active = false; }; }, [range, t]);
  const csv = async () => { try { const res = await fetch(`/api/v1/admin/reports/operations.csv?${new URLSearchParams(range)}`, { credentials: 'include' });
    if (!res.ok) throw new Error(t('Export failed', 'Ekspor gagal')); const url = URL.createObjectURL(await res.blob()); const a = document.createElement('a'); a.href = url; a.download = 'egvox-operations-report.csv'; a.click(); URL.revokeObjectURL(url); }
    catch (e) { setError(errorText(e, t('Export failed', 'Ekspor gagal'))); } };
  const h = (v: number | null) => (v === null || v === undefined ? '—' : t(`${v} h`, `${v} jam`));
  return <section className={card}><div className="flex flex-wrap items-end justify-between gap-2"><div><h2 className="font-bold">{t('Operational report', 'Laporan operasional')}</h2>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t('Backlogs are current; throughput uses the selected window. Figures come from stored records only.', 'Backlog bersifat terkini; throughput memakai rentang terpilih. Angka hanya dari catatan tersimpan.')}</p></div>
    <div className="flex gap-2"><select className={input} value={days} onChange={(e) => setDays(Number(e.target.value))}>{[7, 30, 90, 365].map((d) => <option key={d} value={d}>{t(`Last ${d} days`, `${d} hari terakhir`)}</option>)}</select>
      <button className={secondaryBtn} onClick={() => void csv()}>CSV</button></div></div>
    <Notice error={error} />
    {!r ? (error ? null : <LoadingBlock />) : <div className="mt-3 space-y-4 text-sm">
      <div><p className="font-semibold">{t('Verification & moderation', 'Verifikasi & moderasi')}</p><div className="mt-2 grid gap-2 sm:grid-cols-4">
        <Metric label={t('Verification backlog', 'Backlog verifikasi')} value={r.verification.backlog} /><Metric label={t('Oldest waiting', 'Menunggu terlama')} value={h(r.verification.oldest_waiting_hours)} />
        <Metric label={t('Median verification decision', 'Median keputusan verifikasi')} value={h(r.verification.median_decision_hours)} />
        <Metric label={t('Listings awaiting moderation', 'Listing menunggu moderasi')} value={r.moderation.freelancer_profiles_waiting + r.moderation.service_listings_waiting + r.moderation.project_listings_waiting} />
        <Metric label={t('Median project moderation', 'Median moderasi project')} value={h(r.moderation.project_median_decision_hours)} /><Metric label={t('Median listing moderation', 'Median moderasi listing')} value={h(r.moderation.listing_median_decision_hours)} /></div></div>
      <div><p className="font-semibold">{t('QA & Work Orders', 'QA & Work Order')}</p><div className="mt-2 grid gap-2 sm:grid-cols-4">
        <Metric label={t('QA batches open', 'Batch QA terbuka')} value={r.qa.reviews_open} /><Metric label={t('QA batches finalized', 'Batch QA final')} value={r.qa.reviews_finalized_in_window} />
        <Metric label={t('QA decisions', 'Keputusan QA')} value={Object.entries(r.qa.decisions_in_window).map(([k, v]) => `${k} ${v}`).join(' · ') || 0} />
        <Metric label={t('Work Orders created', 'Work Order dibuat')} value={r.work_orders.created_in_window} />
        <Metric label={t('Work Orders by status', 'Work Order per status')} value={Object.entries(r.work_orders.by_status).map(([k, v]) => `${k} ${v}`).join(' · ') || 0} />
        <Metric label={t('Open disputes', 'Sengketa terbuka')} value={r.work_orders.disputes_open} /><Metric label={t('Disputes resolved', 'Sengketa selesai')} value={r.work_orders.disputes_resolved_in_window} /></div></div>
      <div><p className="font-semibold">{t('Payouts & enterprise invoices', 'Payout & invoice enterprise')}</p>
        {!Object.keys(r.payouts).length && !Object.keys(r.enterprise_invoices).length ? <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{t('No payouts or enterprise invoices yet.', 'Belum ada payout atau invoice enterprise.')}</p> : null}
        <div className="mt-2 grid gap-2 sm:grid-cols-4">
          {Object.entries(r.payouts).map(([c, p]) => <React.Fragment key={'p' + c}><Metric label={t(`Payouts paid (${c})`, `Payout dibayar (${c})`)} value={formatMinor(p.paid_minor, c, locale)} />
            <Metric label={t(`Payouts pending (${c})`, `Payout tertunda (${c})`)} value={formatMinor(p.pending_minor, c, locale)} /></React.Fragment>)}
          {Object.entries(r.enterprise_invoices).map(([c, i]) => <React.Fragment key={'i' + c}><Metric label={t(`Invoices paid (${c})`, `Invoice lunas (${c})`)} value={formatMinor(i.paid_in_window_minor, c, locale)} />
            <Metric label={t(`Outstanding (${c})`, `Belum dibayar (${c})`)} value={`${formatMinor(i.outstanding_minor, c, locale)} · ${t(`${i.overdue_count} overdue`, `${i.overdue_count} terlambat`)}`} />
            <Metric label={t(`Credited (${c})`, `Dikreditkan (${c})`)} value={formatMinor(i.credited_in_window_minor, c, locale)} />
            <Metric label={t('Bank transfers awaiting approval', 'Transfer bank menunggu persetujuan')} value={i.bank_settlements_awaiting_approval} /></React.Fragment>)}</div></div>
      <div><p className="font-semibold">{t('Rights & privacy', 'Hak & privasi')}</p><div className="mt-2 grid gap-2 sm:grid-cols-4">
        <Metric label={t('Rights declarations awaiting review', 'Deklarasi hak menunggu review')} value={r.rights_privacy.rights_declarations_awaiting_review} />
        <Metric label={t('Privacy requests open / overdue', 'Permintaan privasi terbuka / terlambat')} value={`${r.rights_privacy.dsr_open} / ${r.rights_privacy.dsr_overdue}`} />
        <Metric label={t('Privacy requests closed', 'Permintaan privasi ditutup')} value={r.rights_privacy.dsr_closed_in_window} /><Metric label={t('Active legal holds', 'Legal hold aktif')} value={r.rights_privacy.legal_holds_active} /></div></div>
      <p className="text-xs text-[var(--egvox-text-muted)]">{t('Generated', 'Dibuat')} {when(r.generated_at, locale)}</p></div>}</section>;
};
