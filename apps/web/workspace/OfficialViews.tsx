'use client';
// Phase 15 — Official Project & Workforce Operations (Master PRD §11.3–11.4). Every value comes from FastAPI: Official
// Projects generated from signed enterprise contracts, internal cost plans, work packages, milestone gates, restricted
// capacity invitations to eligible marketplace freelancers and the PM dashboard. Invitations are non-binding capacity
// confirmations; funded engagements are Phase 16 production offers (ProductionViews). Enterprises see aggregates only, never freelancer identities.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { activeEnterpriseOrg } from './EnterpriseViews';
import { EnterpriseProductionPanel, FinanceReconciliationOverview, ProductionPanel } from './ProductionViews';
import { card, formatMinor, input, LoadingBlock, minorExponent, Notice, primaryBtn, secondaryBtn, statusLabel, StatusPill, toMinor } from './recruitment-ui';

type WorkPackage = { id: string; code: string; title: string; scope: string; role_id: string; target_quantity: number; quantity_unit: string; required_capacity: number;
  capacity_period: string; milestone_sequence: number | null; due_date: string | null; status: string; confirmed_capacity: number; pending_capacity?: number; capacity_gap?: number };
type Milestone = { id?: string; sequence: number; title: string; amount_minor: number; due_date: string | null; status: string; status_reason?: string | null };
type Allocation = { id: string; work_package_code: string; public_handle: string; capacity_units: number; capacity_period: string; status: string; expires_at: string; response_reason: string | null; email_status?: 'sent' | 'failed' | 'skipped' | null; email_error_code?: string | null };
type Project = { id: string; code: string; title: string; status: string; currency: string; budget_minor: number; planned_cost_minor?: number; company_legal_name?: string;
  cost_plan?: { label: string; role_id?: string | null; amount_minor: number }[]; start_date: string | null; end_date: string | null; status_reason?: string | null;
  milestones: Milestone[]; work_packages: WorkPackage[]; allocations?: Allocation[]; events?: { action: string; created_at: string }[]; viewer: { manage: boolean; ops: boolean } };
type Eligible = { freelancer_user_id: string; listing_id: string; public_handle: string; headline: string; country_code: string; city: string; availability_status: string;
  capacity_units: number; capacity_period: string; listing_title: string; allocated: boolean };
type Delivery = { email?: { status: 'sent' | 'failed' | 'skipped'; error_code: string | null }[] };
const EMAIL_LABEL: Record<'sent' | 'failed' | 'skipped', [string, string]> = { sent: ['Email sent', 'Email terkirim'], failed: ['Email failed', 'Email gagal'], skipped: ['Email not sent', 'Email tidak dikirim'] };
function deliveryText(r: Delivery, t: (en: string, id: string) => string) {
  const e = r.email?.[0];
  if (!e) return '';
  if (e.status === 'sent') return t('Email notification sent.', 'Notifikasi email terkirim.');
  if (e.status === 'skipped') return t('Email not sent (recipient account inactive or without email); in-app notification created.', 'Email tidak dikirim (akun penerima tidak aktif atau tanpa email); notifikasi di aplikasi dibuat.');
  return t('Email delivery failed (email service unavailable); in-app notification created.', 'Email gagal terkirim (layanan email belum tersedia); notifikasi di aplikasi dibuat.');
}

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body) });
const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const ROLE: Record<string, [string, string]> = { freelancer_contributor: ['Video Contributor', 'Kontributor Video'], freelancer_annotator: ['Data Annotator', 'Anotator Data'], freelancer_qa_specialist: ['QA Specialist', 'Spesialis QA'] };
const UNIT_ID: Record<string, string> = { video_hours: 'jam video', clips: 'klip', sessions: 'sesi', tasks: 'tugas', frames: 'frame' };
const PERIOD_ID: Record<string, string> = { day: 'hari', week: 'minggu', month: 'bulan' };

const Bar: React.FC<{ value: number; max: number }> = ({ value, max }) => <div className="h-2 w-full rounded-full bg-[var(--egvox-bg-subtle)]" role="progressbar" aria-valuenow={value} aria-valuemax={max}>
  <div className="h-2 rounded-full bg-[#027F86]" style={{ width: `${Math.min(100, max ? Math.round((value / max) * 100) : 0)}%` }} /></div>;

// ------------------------------------------------------------------------------------------- project detail (PM)
const ProjectDetail: React.FC<{ projectId: string; onChanged: () => void }> = ({ projectId, onChanged }) => {
  const { t, id, locale } = useT();
  const [p, setP] = useState<Project | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [cost, setCost] = useState<{ label: string; amount: string }[]>([]); const [reason, setReason] = useState('');
  const [wp, setWp] = useState({ title: '', scope: '', role_id: 'freelancer_contributor', target_quantity: '', quantity_unit: 'video_hours', required_capacity: '', capacity_period: 'week', target_locations: '', milestone_sequence: '', due_date: '' });
  const [openWp, setOpenWp] = useState(''); const [eligible, setEligible] = useState<Eligible[]>([]); const [invite, setInvite] = useState<Record<string, string>>({});
  const load = useCallback(async () => { const r = await egvoxApi<Project>('/official/projects/' + projectId); setP(r);
    setCost((r.cost_plan || []).map((c) => ({ label: c.label, amount: String(c.amount_minor / 10 ** minorExponent(r.currency)) }))); }, [projectId]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load project', 'Tidak dapat memuat project'))); } })(); return () => { active = false; }; }, [load, t]);
  const act = async <R,>(fn: () => Promise<R>, ok: string | ((r: R) => string)) => { setBusy(true); setError(''); setNotice(''); try { const r = await fn(); setNotice(typeof ok === 'function' ? ok(r) : ok); await load(); onChanged(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  const loadEligible = async (wpId: string) => { setOpenWp(openWp === wpId ? '' : wpId); if (openWp === wpId) return; try { setEligible((await egvoxApi<{ items: Eligible[] }>(`/official/work-packages/${wpId}/eligible`)).items); } catch (e) { setError(errorText(e, t('Unable to load eligible freelancers', 'Tidak dapat memuat freelancer yang memenuhi syarat'))); } };
  if (!p) return <div className="mt-3"><Notice error={error} /><LoadingBlock /></div>;
  const m = (v: number | undefined) => formatMinor(v ?? 0, p.currency, locale); const manage = p.viewer.manage; const closed = ['completed', 'canceled'].includes(p.status);
  return <div className="mt-3 space-y-3 rounded-xl border border-[var(--egvox-border-default)] p-4 text-xs">
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="text-sm font-bold">{p.code} · {p.title}</h3><p className="text-[var(--egvox-text-muted)]">{p.company_legal_name} · {p.start_date || '—'} → {p.end_date || '—'}</p></div><StatusPill value={p.status} /></div>
    <Notice error={error} notice={notice} />
    <div className="grid gap-2 sm:grid-cols-3"><div className={card + ' p-3'}><p className="text-[var(--egvox-text-muted)]">{t('Contract budget', 'Anggaran kontrak')}</p><p className="text-lg font-bold tabular-nums">{m(p.budget_minor)}</p></div>
      <div className={card + ' p-3'}><p className="text-[var(--egvox-text-muted)]">{t('Planned cost', 'Rencana biaya')}</p><p className="text-lg font-bold tabular-nums">{m(p.planned_cost_minor)}</p></div>
      <div className={card + ' p-3'}><p className="text-[var(--egvox-text-muted)]">{t('Planned margin', 'Margin rencana')}</p><p className="text-lg font-bold tabular-nums">{m(p.budget_minor - (p.planned_cost_minor || 0))}</p></div></div>
    {manage && !closed && <section><p className="font-semibold">{t('Internal cost plan', 'Rencana biaya internal')}</p>
      {cost.map((c, i) => <div key={i} className="mt-1 grid gap-2 sm:grid-cols-[1fr_160px_auto]"><input value={c.label} onChange={(e) => setCost(cost.map((x, j) => j === i ? { ...x, label: e.target.value } : x))} className={input + ' mt-0'} placeholder={t('Cost line', 'Baris biaya')} />
        <input value={c.amount} onChange={(e) => setCost(cost.map((x, j) => j === i ? { ...x, amount: e.target.value } : x))} className={input + ' mt-0'} inputMode="decimal" placeholder={p.currency} />
        <button type="button" className="text-[#C43D3D]" onClick={() => setCost(cost.filter((_, j) => j !== i))}>{t('Remove', 'Hapus')}</button></div>)}
      <div className="mt-1 flex gap-2"><button type="button" className={secondaryBtn} onClick={() => setCost([...cost, { label: '', amount: '' }])}>{t('+ Line', '+ Baris')}</button>
        <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi(`/official/projects/${p.id}`, { method: 'PATCH', body: JSON.stringify({ cost_plan: cost.map((c) => ({ label: c.label, amount_minor: toMinor(c.amount, p.currency) ?? -1 })) }) }), t('Cost plan saved.', 'Rencana biaya disimpan.'))}>{t('Save cost plan', 'Simpan rencana biaya')}</button></div></section>}

    <section><p className="font-semibold">{t('Milestone gates', 'Milestone gate')}</p>
      <div className="mt-1 space-y-1">{p.milestones.map((ms) => <div key={ms.sequence} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
        <span>{ms.sequence}. {ms.title} · <span className="tabular-nums">{m(ms.amount_minor)}</span>{ms.status_reason ? ` · ${ms.status_reason}` : ''}</span>
        <span className="flex items-center gap-2"><StatusPill value={ms.status} />{manage && ms.id && !closed && <>
          {['planned', 'blocked', 'ready_for_review'].includes(ms.status) && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/milestones/${ms.id}/status`, { status: 'in_progress' }), t('Gate in progress.', 'Gate berjalan.'))}>{t('Start', 'Mulai')}</button>}
          {ms.status === 'in_progress' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/milestones/${ms.id}/status`, { status: 'ready_for_review' }), t('Gate ready for enterprise review.', 'Gate siap ditinjau enterprise.'))}>{t('Ready for review', 'Siap ditinjau')}</button>}
          {['planned', 'in_progress', 'ready_for_review'].includes(ms.status) && <button type="button" disabled={busy || reason.trim().length < 5} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/official/milestones/${ms.id}/status`, { status: 'blocked', reason }), t('Gate blocked.', 'Gate diblokir.'))}>{t('Block', 'Blokir')}</button>}</>}</span></div>)}</div>
      {manage && !closed && <input value={reason} onChange={(e) => setReason(e.target.value)} className={input} placeholder={t('Reason (for blocking, pausing or canceling)', 'Alasan (untuk memblokir, menjeda atau membatalkan)')} />}</section>

    <section><p className="font-semibold">{t('Work packages & capacity', 'Work package & kapasitas')}</p>
      {p.work_packages.map((w) => <div key={w.id} className="mt-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
        <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{w.code} · {w.title} · {(id ? ROLE[w.role_id]?.[1] : ROLE[w.role_id]?.[0]) || w.role_id}</span><StatusPill value={w.status} /></div>
        <p className="mt-1 text-[var(--egvox-text-muted)]">{w.target_quantity} {id ? UNIT_ID[w.quantity_unit] || w.quantity_unit : w.quantity_unit.replace('_', ' ')}{w.milestone_sequence ? ` · ${t('gate', 'gate')} ${w.milestone_sequence}` : ''}{w.due_date ? ` · ${t('due', 'tenggat')} ${w.due_date}` : ''}</p>
        <div className="mt-1 flex items-center gap-2"><Bar value={w.confirmed_capacity} max={w.required_capacity} /><span className="whitespace-nowrap tabular-nums">{w.confirmed_capacity}/{w.required_capacity} {t('per', 'per')} {id ? PERIOD_ID[w.capacity_period] : w.capacity_period}{w.pending_capacity ? ` (+${w.pending_capacity} ${t('pending', 'tertunda')})` : ''}</span></div>
        {manage && !closed && <div className="mt-2 flex flex-wrap gap-2">
          {w.status === 'draft' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/work-packages/${w.id}/status`, { status: 'open' }), t('Work package opened.', 'Work package dibuka.'))}>{t('Open', 'Buka')}</button>}
          {w.status === 'open' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/work-packages/${w.id}/status`, { status: 'in_progress' }), t('Work started.', 'Pekerjaan dimulai.'))}>{t('Start work', 'Mulai pekerjaan')}</button>}
          {w.status === 'in_progress' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/work-packages/${w.id}/status`, { status: 'completed' }), t('Work package completed.', 'Work package selesai.'))}>{t('Complete', 'Selesaikan')}</button>}
          {['draft', 'open', 'in_progress'].includes(w.status) && <button type="button" className={secondaryBtn} onClick={() => void loadEligible(w.id)}>{openWp === w.id ? t('Hide supply', 'Sembunyikan supply') : t('Find eligible freelancers', 'Cari freelancer yang memenuhi syarat')}</button>}</div>}
        {openWp === w.id && <div className="mt-2 space-y-1 rounded-lg bg-[var(--egvox-bg-subtle)] p-2">
          <p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Restricted invitation (not a public listing). Invitations are non-binding capacity confirmations; the operating organization then sends a funded, binding offer.', 'Undangan terbatas (bukan listing publik). Undangan adalah konfirmasi kapasitas tidak mengikat; organisasi operasional kemudian mengirim penawaran mengikat yang sudah didanai.')}</p>
          {!eligible.length && <p>{t('No eligible freelancers for this role and location.', 'Tidak ada freelancer yang memenuhi syarat untuk peran dan lokasi ini.')}</p>}
          {eligible.map((e) => <div key={e.freelancer_user_id} className="flex flex-wrap items-center justify-between gap-2">
            <span><span className="font-semibold">@{e.public_handle}</span> · {e.country_code} {e.city} · {e.listing_title} · {e.capacity_units}/{id ? PERIOD_ID[e.capacity_period] : e.capacity_period} · <StatusPill value={e.availability_status} /></span>
            {e.allocated ? <span className="text-[var(--egvox-text-muted)]">{t('invited', 'diundang')}</span> : <span className="flex items-center gap-1"><input value={invite[e.freelancer_user_id] || ''} onChange={(ev) => setInvite({ ...invite, [e.freelancer_user_id]: ev.target.value })} className={input + ' mt-0 w-20'} inputMode="numeric" placeholder={t('units', 'unit')} />
              <button type="button" disabled={busy || !Number(invite[e.freelancer_user_id])} className={secondaryBtn} onClick={() => void act(async () => { const r = await post<Delivery>(`/official/work-packages/${w.id}/allocations`, { freelancer_user_id: e.freelancer_user_id, listing_id: e.listing_id, capacity_units: Number(invite[e.freelancer_user_id]), capacity_period: w.capacity_period }); setEligible((await egvoxApi<{ items: Eligible[] }>(`/official/work-packages/${w.id}/eligible`)).items); return r; }, (r) => t('Invitation sent.', 'Undangan dikirim.') + ' ' + deliveryText(r, t))}>{t('Invite', 'Undang')}</button></span>}</div>)}</div>}
      </div>)}
      {manage && !closed && <div className="mt-3 grid gap-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-3 sm:grid-cols-3">
        <p className="font-semibold sm:col-span-3">{t('New work package', 'Work package baru')}</p>
        <input value={wp.title} onChange={(e) => setWp({ ...wp, title: e.target.value })} className={input + ' mt-0'} placeholder={t('Title', 'Judul')} />
        <select value={wp.role_id} onChange={(e) => setWp({ ...wp, role_id: e.target.value })} className={input + ' mt-0'}>{Object.entries(ROLE).map(([k, v]) => <option key={k} value={k}>{id ? v[1] : v[0]}</option>)}</select>
        <select value={wp.milestone_sequence} onChange={(e) => setWp({ ...wp, milestone_sequence: e.target.value })} className={input + ' mt-0'}><option value="">{t('Milestone gate', 'Milestone gate')}</option>{p.milestones.map((ms) => <option key={ms.sequence} value={ms.sequence}>{ms.sequence}. {ms.title}</option>)}</select>
        <textarea value={wp.scope} onChange={(e) => setWp({ ...wp, scope: e.target.value })} rows={2} className={input + ' mt-0 sm:col-span-3'} placeholder={t('Scope', 'Lingkup')} />
        <div className="grid grid-cols-2 gap-2"><input value={wp.target_quantity} onChange={(e) => setWp({ ...wp, target_quantity: e.target.value })} className={input + ' mt-0'} inputMode="decimal" placeholder={t('Quantity', 'Kuantitas')} />
          <select value={wp.quantity_unit} onChange={(e) => setWp({ ...wp, quantity_unit: e.target.value })} className={input + ' mt-0'}>{Object.keys(UNIT_ID).map((u) => <option key={u} value={u}>{id ? UNIT_ID[u] : u.replace('_', ' ')}</option>)}</select></div>
        <div className="grid grid-cols-2 gap-2"><input value={wp.required_capacity} onChange={(e) => setWp({ ...wp, required_capacity: e.target.value })} className={input + ' mt-0'} inputMode="numeric" placeholder={t('Capacity', 'Kapasitas')} />
          <select value={wp.capacity_period} onChange={(e) => setWp({ ...wp, capacity_period: e.target.value })} className={input + ' mt-0'}>{Object.keys(PERIOD_ID).map((u) => <option key={u} value={u}>{id ? PERIOD_ID[u] : u}</option>)}</select></div>
        <div className="grid grid-cols-2 gap-2"><input value={wp.target_locations} onChange={(e) => setWp({ ...wp, target_locations: e.target.value })} className={input + ' mt-0'} placeholder={t('Countries (ID, SG)', 'Negara (ID, SG)')} />
          <input type="date" value={wp.due_date} onChange={(e) => setWp({ ...wp, due_date: e.target.value })} className={input + ' mt-0'} /></div>
        <button type="button" disabled={busy || wp.title.length < 3 || wp.scope.length < 10 || !Number(wp.target_quantity) || !Number(wp.required_capacity)} className={primaryBtn + ' sm:col-span-3'}
          onClick={() => void act(async () => { await post(`/official/projects/${p.id}/work-packages`, { title: wp.title, scope: wp.scope, role_id: wp.role_id, target_quantity: Number(wp.target_quantity), quantity_unit: wp.quantity_unit,
            required_capacity: Number(wp.required_capacity), capacity_period: wp.capacity_period, target_locations: wp.target_locations.split(',').map((x) => x.trim().toUpperCase()).filter(Boolean),
            milestone_sequence: wp.milestone_sequence ? Number(wp.milestone_sequence) : null, due_date: wp.due_date || null }); setWp({ ...wp, title: '', scope: '' }); }, t('Work package planned.', 'Work package direncanakan.'))}>{t('Add work package', 'Tambah work package')}</button></div>}</section>

    {p.allocations && <section><p className="font-semibold">{t('Allocations', 'Alokasi')}</p>
      {!p.allocations.length && <p className="text-[var(--egvox-text-muted)]">{t('No allocations yet.', 'Belum ada alokasi.')}</p>}
      {p.allocations.map((a) => <div key={a.id} className="mt-1 flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
        <span>{a.work_package_code} · @{a.public_handle} · {a.capacity_units}/{id ? PERIOD_ID[a.capacity_period] : a.capacity_period}{a.status === 'invited' ? ` · ${t('expires', 'kedaluwarsa')} ${new Date(a.expires_at).toLocaleDateString(locale)}` : ''}{a.response_reason ? ` · ${a.response_reason}` : ''}{a.email_status ? <span className={'ml-2 rounded-full px-2 py-0.5 text-[10px] font-semibold ' + (a.email_status === 'sent' ? 'bg-[#E6F4EF] text-[#1D6B52]' : 'bg-[#FDECEC] text-[#9B2C2C]')}>{EMAIL_LABEL[a.email_status][id ? 1 : 0]}</span> : null}</span>
        <span className="flex items-center gap-2"><StatusPill value={a.status} />{manage && a.status === 'active' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/allocations/${a.id}/status`, { status: 'released', reason: 'Released by project manager' }), t('Allocation released.', 'Alokasi dilepas.'))}>{t('Release', 'Lepas')}</button>}
          {manage && ['invited', 'accepted'].includes(a.status) && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/allocations/${a.id}/status`, { status: 'withdrawn', reason: 'Withdrawn by project manager' }), t('Invitation withdrawn.', 'Undangan ditarik.'))}>{t('Withdraw', 'Tarik')}</button>}</span></div>)}</section>}

    {manage && !closed && <div className="flex flex-wrap gap-2 border-t border-[var(--egvox-border-default)] pt-3">
      {['planning', 'paused'].includes(p.status) && <button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/official/projects/${p.id}/status`, { status: 'active' }), t('Project active.', 'Project aktif.'))}>{t('Activate', 'Aktifkan')}</button>}
      {p.status === 'active' && <button type="button" disabled={busy || reason.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/official/projects/${p.id}/status`, { status: 'paused', reason }), t('Project paused.', 'Project dijeda.'))}>{t('Pause', 'Jeda')}</button>}
      {p.status === 'active' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/projects/${p.id}/status`, { status: 'completed' }), t('Project completed.', 'Project selesai.'))}>{t('Complete', 'Selesaikan')}</button>}
      <button type="button" disabled={busy || reason.trim().length < 5} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/official/projects/${p.id}/status`, { status: 'canceled', reason }), t('Project canceled.', 'Project dibatalkan.'))}>{t('Cancel project', 'Batalkan project')}</button></div>}
    <ProductionPanel projectId={p.id} milestones={p.milestones} />
    {p.events && p.events.length > 0 && <details><summary className="cursor-pointer font-semibold">{t('Operations log', 'Log operasi')}</summary><ul className="mt-1">{p.events.map((e, i) => <li key={i}>{new Date(e.created_at).toLocaleString(locale)} · {e.action}</li>)}</ul></details>}
  </div>;
};

// ------------------------------------------------------------------------------------------- PM console
export const OfficialProjectsConsole: React.FC = () => {
  const { t, locale } = useT();
  const [dash, setDash] = useState<{ projects: Record<string, number>; capacity_gaps: { id: string; project_code: string; code: string; title: string; required_capacity: number; confirmed_capacity: number; due_date: string | null }[];
    pending_invitations: number; lapsed_invitations: number; overdue_work_packages: number; blocked_milestones: number; contracts_ready: number } | null>(null);
  const [rows, setRows] = useState<{ id: string; code: string; title: string; status: string; company_legal_name: string; currency: string; budget_minor: number; work_packages: number; confirmed_allocations: number; blocked_milestones: number; project_manager: string | null }[]>([]);
  const [ready, setReady] = useState<{ id: string; contract_number: string; company_legal_name: string; currency: string; total_minor: number }[]>([]);
  const [open, setOpen] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [canManage, setCanManage] = useState(false);
  const load = useCallback(async () => { try { setDash(await egvoxApi('/official/dashboard')); setRows((await egvoxApi<{ items: typeof rows }>('/official/projects')).items);
      try { setReady((await egvoxApi<{ items: typeof ready }>('/official/contracts/ready')).items); setCanManage(true); } catch { setReady([]); setCanManage(false); } }
    catch (e) { setError(errorText(e, t('Unable to load Official Projects', 'Tidak dapat memuat Official Project'))); setRows([]); } }, [t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const generate = async (contractId: string) => { setError(''); try { const r = await post<{ id: string; code: string }>('/official/projects', { contract_id: contractId }); setOpen(r.id); setNotice(t(`${r.code} generated.`, `${r.code} dibuat.`)); await load(); }
    catch (e) { setError(errorText(e, t('Generation failed', 'Pembuatan gagal'))); } };
  if (!dash) return <><Notice error={error} /><LoadingBlock /></>;
  return <div className="space-y-4">
    <section className={card}><h2 className="font-bold">{t('Official EgvoX recruitment', 'Rekrutmen Official EgvoX')}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('Official EgvoX is EgvoX\'s internal recruiter for enterprise Official Projects. Generate a project from a signed enterprise contract, add work packages, then invite eligible freelancers. Each invitation is sent to the freelancer in the app and by email; the email outcome is shown per allocation.', 'Official EgvoX adalah perekrut internal EgvoX untuk Official Project enterprise. Buat project dari kontrak enterprise yang sudah ditandatangani, tambahkan work package, lalu undang freelancer yang memenuhi syarat. Setiap undangan dikirim ke freelancer di aplikasi dan lewat email; hasil pengiriman email ditampilkan per alokasi.')}</p></section>
    <section className="grid gap-3 sm:grid-cols-3 lg:grid-cols-6">{[[t('Active projects', 'Project aktif'), dash.projects.active ?? 0], [t('In planning', 'Perencanaan'), dash.projects.planning ?? 0], [t('Contracts ready', 'Kontrak siap'), dash.contracts_ready],
      [t('Pending invitations', 'Undangan tertunda'), dash.pending_invitations], [t('Overdue work packages', 'Work package terlambat'), dash.overdue_work_packages], [t('Blocked gates', 'Gate diblokir'), dash.blocked_milestones]].map(([l, v]) =>
      <div key={String(l)} className={card}><p className="text-xs text-[var(--egvox-text-muted)]">{l}</p><p className="mt-1 text-2xl font-bold tabular-nums">{v}</p></div>)}</section>
    <Notice error={error} notice={notice} />
    {canManage && ready.length > 0 && <section className={card}><h2 className="font-bold">{t('Signed contracts ready for an Official Project', 'Kontrak bertanda tangan siap menjadi Official Project')}</h2>
      <div className="mt-2 space-y-2">{ready.map((c) => <div key={c.id} className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-sm">
        <span>{c.contract_number} · {c.company_legal_name} · <span className="tabular-nums">{formatMinor(c.total_minor, c.currency, locale)}</span></span>
        <button type="button" className={primaryBtn} onClick={() => void generate(c.id)}>{t('Generate Official Project', 'Buat Official Project')}</button></div>)}</div></section>}
    {dash.capacity_gaps.length > 0 && <section className={card}><h2 className="font-bold">{t('Capacity gaps', 'Kekurangan kapasitas')}</h2>
      <div className="mt-2 space-y-2 text-xs">{dash.capacity_gaps.map((g) => <div key={g.id} className="grid items-center gap-2 sm:grid-cols-[1fr_200px]"><span>{g.project_code} · {g.code} · {g.title}{g.due_date ? ` · ${t('due', 'tenggat')} ${g.due_date}` : ''}</span>
        <span className="flex items-center gap-2"><Bar value={g.confirmed_capacity} max={g.required_capacity} /><span className="tabular-nums">{g.confirmed_capacity}/{g.required_capacity}</span></span></div>)}</div></section>}
    <FinanceReconciliationOverview />
    <section className={card}><h2 className="font-bold">{t('Official Projects', 'Official Project')}</h2>
      {!rows.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No Official Projects yet.', 'Belum ada Official Project.')}</p>}
      <div className="mt-3 space-y-2">{rows.map((r) => <div key={r.id}><button type="button" onClick={() => setOpen(open === r.id ? '' : r.id)} className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
        <span><span className="font-semibold">{r.code} · {r.title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{r.company_legal_name} · {formatMinor(r.budget_minor, r.currency, locale)} · {r.work_packages} WP · {r.confirmed_allocations} {t('confirmed allocations', 'alokasi terkonfirmasi')} · PM {r.project_manager || '—'}</span></span>
        <StatusPill value={r.status} /></button>{open === r.id && <ProjectDetail projectId={r.id} onChanged={() => void load()} />}</div>)}</div></section>
  </div>;
};

// ------------------------------------------------------------------------------------------- freelancer invitations
export const FreelancerAllocationsView: React.FC = () => {
  const { t, id, locale } = useT();
  const [data, setData] = useState<{ items: { id: string; status: string; capacity_units: number; capacity_period: string; message: string; expires_at: string; role_id: string; project_code: string; project_title: string;
    work_package_code: string; work_package_title: string; scope: string; due_date: string | null; target_locations: string[] }[]; notice: string } | null>(null);
  const [reason, setReason] = useState<Record<string, string>>({}); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => { try { setData(await egvoxApi('/freelancer/allocations')); } catch (e) { setError(errorText(e, t('Unable to load invitations', 'Tidak dapat memuat undangan'))); setData({ items: [], notice: '' }); } }, [t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const respond = async (aid: string, decision: string) => { setError(''); try { await post(`/freelancer/allocations/${aid}/respond`, { decision, reason: reason[aid] || '' }); setNotice(decision === 'accepted' ? t('Capacity confirmed.', 'Kapasitas dikonfirmasi.') : t('Invitation declined.', 'Undangan ditolak.')); await load(); }
    catch (e) { setError(errorText(e, t('Response failed', 'Tanggapan gagal'))); } };
  if (!data) return <LoadingBlock />;
  if (!data.items.length) return null;
  return <section className={card}><h2 className="font-bold">{t('Official EgvoX — recruitment offers', 'Official EgvoX — penawaran rekrutmen')}</h2><p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{data.notice}</p>
    <Notice error={error} notice={notice} />
    <div className="mt-3 space-y-2">{data.items.map((a) => <div key={a.id} className="rounded-xl border border-[var(--egvox-border-default)] p-3 text-sm">
      <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{a.project_code} · {a.work_package_code} · {a.work_package_title}</span><StatusPill value={a.status} /></div>
      <p className="mt-1 text-xs">{a.scope}</p>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{(id ? ROLE[a.role_id]?.[1] : ROLE[a.role_id]?.[0])} · {a.capacity_units}/{id ? PERIOD_ID[a.capacity_period] : a.capacity_period}{a.target_locations?.length ? ` · ${a.target_locations.join(', ')}` : ''}{a.due_date ? ` · ${t('due', 'tenggat')} ${a.due_date}` : ''} · {t('reply by', 'jawab sebelum')} {new Date(a.expires_at).toLocaleDateString(locale)}</p>
      {a.message && <p className="mt-1 text-xs">{a.message}</p>}
      {a.status === 'invited' && <div className="mt-2 flex flex-wrap gap-2"><button type="button" className={primaryBtn} onClick={() => void respond(a.id, 'accepted')}>{t('Confirm capacity', 'Konfirmasi kapasitas')}</button>
        <input value={reason[a.id] || ''} onChange={(e) => setReason({ ...reason, [a.id]: e.target.value })} className={input + ' mt-0 max-w-xs'} placeholder={t('Reason to decline', 'Alasan menolak')} />
        <button type="button" disabled={(reason[a.id] || '').trim().length < 3} className={secondaryBtn} onClick={() => void respond(a.id, 'declined')}>{t('Decline', 'Tolak')}</button></div>}
    </div>)}</div></section>;
};

// ------------------------------------------------------------------------------------------- enterprise view
export const EnterpriseProjectsView: React.FC = () => {
  const { t, locale } = useT();
  const [rows, setRows] = useState<{ id: string; code: string; title: string; status: string; currency: string; budget_minor: number; start_date: string | null; end_date: string | null; milestones: number; milestones_ready: number; required_capacity: number; confirmed_capacity: number }[] | null>(null);
  const [orgId, setOrgId] = useState(''); const [open, setOpen] = useState(''); const [detail, setDetail] = useState<Project | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const o = await activeEnterpriseOrg(); if (!active) return; if (!o) { setRows([]); return; } setOrgId(o.id); const r = await egvoxApi<{ items: NonNullable<typeof rows> }>(`/enterprise/organizations/${o.id}/projects`); if (active) setRows(r.items); }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load Official Projects', 'Tidak dapat memuat Official Project'))); setRows([]); } } })(); return () => { active = false; }; }, [t]);
  const toggle = async (pid: string) => { if (open === pid) { setOpen(''); return; } setOpen(pid); setDetail(null); try { setDetail(await egvoxApi<Project>('/official/projects/' + pid)); } catch (e) { setError(errorText(e, t('Unable to load project', 'Tidak dapat memuat project'))); } };
  if (!rows) return <LoadingBlock />;
  return <section className={card}><h2 className="font-bold">{t('Official Projects (managed by EgvoX)', 'Official Project (dikelola EgvoX)')}</h2>
    <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{t('EgvoX allocates and manages the workforce for your contract. You see progress and capacity, not individual contributors.', 'EgvoX mengalokasikan dan mengelola workforce untuk kontrak Anda. Anda melihat progres dan kapasitas, bukan kontributor individual.')}</p>
    <Notice error={error} />
    {!rows.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No Official Project yet. It starts after your contract is signed.', 'Belum ada Official Project. Project dimulai setelah kontrak Anda ditandatangani.')}</p>}
    <div className="mt-3 space-y-2">{rows.map((r) => <div key={r.id}><button type="button" onClick={() => void toggle(r.id)} className="w-full rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
      <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{r.code} · {r.title}</span><StatusPill value={r.status} /></div>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{formatMinor(r.budget_minor, r.currency, locale)} · {r.start_date || '—'} → {r.end_date || '—'} · {t('milestones ready', 'milestone siap')} {r.milestones_ready}/{r.milestones}</p>
      <div className="mt-2 flex items-center gap-2 text-xs"><Bar value={r.confirmed_capacity} max={r.required_capacity} /><span className="whitespace-nowrap">{t('capacity', 'kapasitas')} {r.confirmed_capacity}/{r.required_capacity}</span></div></button>
      {open === r.id && (detail ? <div className="mt-2 space-y-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-xs">
        <p className="font-semibold">{t('Milestones', 'Milestone')}</p>{detail.milestones.map((m) => <p key={m.sequence}>{m.sequence}. {m.title} · {formatMinor(m.amount_minor, detail.currency, locale)} · {statusLabel(m.status, locale)}</p>)}
        <p className="font-semibold">{t('Work packages', 'Work package')}</p>{detail.work_packages.map((w) => <p key={w.code}>{w.code} · {w.title} · {w.confirmed_capacity}/{w.required_capacity} · {statusLabel(w.status, locale)}</p>)}
        {orgId && <EnterpriseProductionPanel projectId={detail.id} projectCode={detail.code} orgId={orgId} />}</div> : <LoadingBlock />)}</div>)}</div></section>;
};
