'use client';
// Phase 17 closure — platform administration in the existing Web PWA visual language: unified verification & moderation queue,
// platform access management (Super Admin) and system configuration status. Rules are enforced by the FastAPI backend.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body) });
const ago = (v: string, id: boolean) => { const h = Math.max(0, Math.round((Date.now() - new Date(v).getTime()) / 3600000));
  return h < 48 ? (id ? `${h} jam` : `${h} h`) : (id ? `${Math.round(h / 24)} hari` : `${Math.round(h / 24)} d`); };

const KIND_LABEL: Record<string, [string, string]> = {
  verification: ['Account & KYB verification', 'Verifikasi akun & KYB'], freelancer_profile: ['Freelancer profile', 'Profil freelancer'],
  service_listing: ['Service listing', 'Listing layanan'], project_listing: ['Vendor project', 'Project vendor'], rights_declaration: ['Rights declaration', 'Deklarasi hak'],
  media_review: ['Media in quarantine / review', 'Media karantina / review'], dispute: ['Dispute', 'Sengketa'], privacy_request: ['Privacy request', 'Permintaan privasi'],
  bank_settlement: ['Bank transfer approval', 'Persetujuan transfer bank'],
};

type QueueItem = { kind: string; id: string | null; title: string; detail: string | null; status: string; waiting_since: string; module: string };
/** Unified verification & moderation queue across review domains; decisions stay in each module. */
export const UnifiedReviewQueue: React.FC<{ onOpen?: (module: string) => void }> = ({ onOpen }) => {
  const { t, id } = useT();
  const [data, setData] = useState<{ items: QueueItem[]; counts: Record<string, number> } | null>(null); const [error, setError] = useState(''); const [kind, setKind] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const r = await egvoxApi<NonNullable<typeof data>>('/admin/review-queue'); if (active) setData(r); }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load the review queue', 'Tidak dapat memuat antrean review'))); setData({ items: [], counts: {} }); } } })(); return () => { active = false; }; }, [t]);
  if (!data) return <LoadingBlock />;
  const items = kind ? data.items.filter((i) => i.kind === kind) : data.items;
  return <section className={card}><h2 className="font-bold">{t('Verification & moderation queue', 'Antrean verifikasi & moderasi')}</h2>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t('Everything waiting for a platform decision, oldest first. Decisions are made in each module.', 'Semua yang menunggu keputusan platform, terlama lebih dulu. Keputusan diambil di modul masing-masing.')}</p>
    <Notice error={error} />
    <div className="mt-3 flex flex-wrap gap-2">
      <button className={secondaryBtn + (kind === '' ? ' border-[#027F86]' : '')} onClick={() => setKind('')}>{t('All', 'Semua')} ({data.items.length})</button>
      {Object.entries(data.counts).map(([k, n]) => <button key={k} className={secondaryBtn + (kind === k ? ' border-[#027F86]' : '')} onClick={() => setKind(k)}>{(KIND_LABEL[k] || [k, k])[id ? 1 : 0]} ({n})</button>)}</div>
    {!items.length ? <p className="mt-4 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('Nothing is waiting for review.', 'Tidak ada yang menunggu review.')}</p>
      : <ul className="mt-3 divide-y text-sm">{items.map((i, n) => <li key={i.kind + (i.id || n)} className="flex flex-wrap items-center justify-between gap-2 py-2.5">
        <span><span className="text-xs font-semibold text-[#027F86]">{(KIND_LABEL[i.kind] || [i.kind, i.kind])[id ? 1 : 0]}</span><span className="block font-medium">{i.title}</span>
          {i.detail ? <span className="text-xs text-[var(--egvox-text-muted)]">{i.detail}</span> : null}</span>
        <span className="flex items-center gap-2 text-xs"><span className="text-[var(--egvox-text-muted)]">{t('waiting', 'menunggu')} {ago(i.waiting_since, id)}</span><StatusPill value={i.status} />
          {onOpen ? <button className={secondaryBtn} onClick={() => onOpen(i.module)}>{t('Open', 'Buka')}</button> : null}</span></li>)}</ul>}</section>;
};

const ROLE_IDS = ['super_admin', 'platform_sales_partnership', 'platform_project_manager', 'data_operations', 'qa_reviewer', 'finance_operator', 'trust_safety', 'compliance_officer'] as const;
type Found = { id: string; display_name: string | null; email: string; status: string; platform_roles: string[] };
type Access = { id: string; display_name: string | null; email: string; status: string; mfa_factors: number;
  platform_roles: { role_id: string; display_name: string; status: string }[]; persona_roles: string[];
  memberships: { organization_name: string; kind: string; role_id: string; status: string }[]; recent_changes: { action: string; metadata: Record<string, unknown>; created_at: string }[] };
type Roster = { role_id: string; display_name: string; holders: { user_id: string; display_name: string | null; email: string; account_status: string }[] }[];

/** Super Admin: grant/revoke platform roles and suspend/reactivate accounts, with reasons (audited). */
export const PlatformAccessAdmin: React.FC = () => {
  const { t, locale } = useT();
  const [q, setQ] = useState(''); const [found, setFound] = useState<Found[] | null>(null); const [sel, setSel] = useState<Access | null>(null);
  const [roster, setRoster] = useState<Roster | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [role, setRole] = useState<string>('finance_operator'); const [reason, setReason] = useState(''); const [busy, setBusy] = useState(false);
  const loadRoster = useCallback(async () => setRoster((await egvoxApi<{ items: Roster }>('/admin/access/roster')).items), []);
  useEffect(() => { let active = true; void (async () => { try { if (active) await loadRoster(); } catch (e) { if (active) setError(errorText(e, t('Unable to load platform roles', 'Tidak dapat memuat peran platform'))); } })(); return () => { active = false; }; }, [loadRoster, t]);
  const search = async () => { setError(''); try { setFound((await egvoxApi<{ items: Found[] }>(`/admin/access/users?q=${encodeURIComponent(q.trim())}`)).items); } catch (e) { setError(errorText(e, t('Search failed', 'Pencarian gagal'))); } };
  const open = async (userId: string) => { setError(''); setNotice(''); try { setSel(await egvoxApi<Access>(`/admin/access/users/${userId}`)); } catch (e) { setError(errorText(e, t('Unable to load the account', 'Tidak dapat memuat akun'))); } };
  const act = async (fn: () => Promise<unknown>, ok: string) => { if (!sel) return; setBusy(true); setError(''); setNotice('');
    try { await fn(); setNotice(ok); setReason(''); await open(sel.id); await loadRoster(); } catch (e) { setError(errorText(e, t('The change failed', 'Perubahan gagal'))); } finally { setBusy(false); } };
  const reasonOk = reason.trim().length >= 10;
  return <div className="space-y-4">
    <section className={card}><h2 className="font-bold">{t('Platform access', 'Akses platform')}</h2>
      <p className="text-xs text-[var(--egvox-text-muted)]">{t('Grant or revoke platform roles and suspend accounts. Every change needs a reason and is recorded in the audit log. Organization roles are managed by each organization.', 'Beri atau cabut peran platform dan tangguhkan akun. Setiap perubahan wajib beralasan dan tercatat di log audit. Peran organisasi dikelola oleh masing-masing organisasi.')}</p>
      <form className="mt-3 flex gap-2" onSubmit={(e) => { e.preventDefault(); void search(); }}>
        <input className={input + ' max-w-md'} placeholder={t('Email or name (min. 3 characters)', 'Email atau nama (min. 3 karakter)')} value={q} onChange={(e) => setQ(e.target.value)} />
        <button type="submit" className={secondaryBtn} disabled={q.trim().length < 3}>{t('Search', 'Cari')}</button></form>
      <Notice error={error} notice={notice} />
      {found ? (!found.length ? <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No accounts match.', 'Tidak ada akun yang cocok.')}</p>
        : <ul className="mt-3 divide-y text-sm">{found.map((u) => <li key={u.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
          <span><b>{u.display_name || '—'}</b> · {u.email}<span className="block text-xs text-[var(--egvox-text-muted)]">{u.platform_roles.join(', ') || t('no platform role', 'tanpa peran platform')}</span></span>
          <span className="flex items-center gap-2"><StatusPill value={u.status} /><button className={secondaryBtn} onClick={() => void open(u.id)}>{t('Manage', 'Kelola')}</button></span></li>)}</ul>) : null}
      {sel ? <div className="mt-4 space-y-3 rounded-xl border p-4 text-sm">
        <div className="flex flex-wrap items-center justify-between gap-2"><p><b>{sel.display_name || '—'}</b> · {sel.email}</p>
          <span className="flex items-center gap-2 text-xs">{sel.mfa_factors ? t('MFA enrolled', 'MFA terdaftar') : t('No MFA factor', 'Belum ada faktor MFA')}<StatusPill value={sel.status} /></span></div>
        <div><p className="text-xs font-semibold">{t('Platform roles', 'Peran platform')}</p>
          <p>{sel.platform_roles.filter((r) => r.status === 'active').map((r) => r.display_name).join(', ') || t('None', 'Tidak ada')}</p></div>
        {sel.memberships.length ? <div><p className="text-xs font-semibold">{t('Organization memberships', 'Keanggotaan organisasi')}</p>
          <ul className="text-xs">{sel.memberships.map((m, i) => <li key={i}>{m.organization_name} ({m.kind}) · {m.role_id} · {m.status}</li>)}</ul></div> : null}
        <label className="block text-xs">{t('Reason (required, recorded in the audit log)', 'Alasan (wajib, dicatat di log audit)')}<input className={input} value={reason} onChange={(e) => setReason(e.target.value)} /></label>
        <div className="flex flex-wrap items-end gap-2">
          <label className="text-xs">{t('Platform role', 'Peran platform')}<select className={input} value={role} onChange={(e) => setRole(e.target.value)}>{ROLE_IDS.map((r) => <option key={r} value={r}>{r}</option>)}</select></label>
          <button className={primaryBtn} disabled={busy || !reasonOk || sel.status !== 'active'} onClick={() => void act(() => post(`/admin/access/users/${sel.id}/roles`, { role_id: role, grant: true, reason: reason.trim() }), t('Role granted.', 'Peran diberikan.'))}>{t('Grant role', 'Beri peran')}</button>
          <button className={secondaryBtn} disabled={busy || !reasonOk} onClick={() => void act(() => post(`/admin/access/users/${sel.id}/roles`, { role_id: role, grant: false, reason: reason.trim() }), t('Role revoked.', 'Peran dicabut.'))}>{t('Revoke role', 'Cabut peran')}</button>
          {sel.status === 'active'
            ? <button className={secondaryBtn + ' text-red-700'} disabled={busy || !reasonOk} onClick={() => void act(() => post(`/admin/access/users/${sel.id}/status`, { status: 'suspended', reason: reason.trim() }), t('Account suspended.', 'Akun ditangguhkan.'))}>{t('Suspend account', 'Tangguhkan akun')}</button>
            : sel.status === 'suspended' ? <button className={secondaryBtn} disabled={busy || !reasonOk} onClick={() => void act(() => post(`/admin/access/users/${sel.id}/status`, { status: 'active', reason: reason.trim() }), t('Account reactivated.', 'Akun diaktifkan kembali.'))}>{t('Reactivate account', 'Aktifkan kembali')}</button> : null}</div>
        {sel.recent_changes.length ? <div><p className="text-xs font-semibold">{t('Recent changes', 'Perubahan terbaru')}</p>
          <ul className="font-mono text-[11px]">{sel.recent_changes.slice(0, 8).map((c, i) => <li key={i}>{new Date(c.created_at).toLocaleString(locale === 'id' ? 'id-ID' : 'en-US')} · {c.action} · {String(c.metadata?.role_id ?? c.metadata?.status ?? '')}</li>)}</ul></div> : null}
      </div> : null}</section>
    <section className={card}><h3 className="font-bold">{t('Platform role holders', 'Pemegang peran platform')}</h3>
      {!roster ? <LoadingBlock /> : <ul className="mt-2 divide-y text-sm">{roster.map((r) => <li key={r.role_id} className="py-2"><b>{r.display_name}</b>
        <span className="ml-2 text-xs text-[var(--egvox-text-muted)]">{r.holders.length ? r.holders.map((h) => `${h.display_name || h.email}${h.account_status !== 'active' ? ` (${h.account_status})` : ''}`).join(', ') : t('nobody assigned', 'belum ada')}</span></li>)}</ul>}</section></div>;
};

type ReadinessItem = { id: string; status: 'ready' | 'action_required' | 'unknown'; detail: string; owner_action: string | null };
type Config = {
  readiness?: { items: ReadinessItem[]; ready: number; total: number }; integrations: Record<string, boolean | null>; public_web_url: string; warnings: string[]; notice: string; release_checks: { id: string; label: string; status: string }[];
  governance: { retention_policies?: { total: number; awaiting_owner_review: number }; privacy_jurisdictions?: { total: number; awaiting_owner_review: number };
    operating_organizations?: Record<string, number>; commission_policies?: Record<string, number>; platform_roles?: Record<string, number> } };
const INTEGRATION_LABEL: Record<string, [string, string]> = {
  payments_international_stripe: ['Stripe (international, USD)', 'Stripe (internasional, USD)'], payments_indonesia_midtrans: ['Midtrans (Indonesia, IDR)', 'Midtrans (Indonesia, IDR)'],
  midtrans_production_mode: ['Midtrans production mode', 'Mode produksi Midtrans'], payouts_indonesia_iris: ['Midtrans Iris payouts', 'Payout Midtrans Iris'],
  email_delivery_smtp: ['Email delivery (SMTP)', 'Pengiriman email (SMTP)'], malware_scanner_configured: ['Malware scanner configured', 'Pemindai malware dikonfigurasi'],
  malware_scanner_reachable: ['Malware scanner reachable', 'Pemindai malware terjangkau'], media_worker_enabled: ['Media pipeline worker', 'Worker pipeline media'],
  lifecycle_worker_enabled: ['Lifecycle worker', 'Worker lifecycle'],
};
const WARNING_LABEL: Record<string, [string, string]> = {
  dual_control_needs_two_finance_operators: ['Bank-transfer dual control needs at least two active Finance Operators.', 'Kontrol ganda transfer bank memerlukan minimal dua Finance Operator aktif.'],
  retention_policies_awaiting_owner_review: ['Retention policies await owner review (Rights & Compliance).', 'Kebijakan retensi menunggu tinjauan owner (Rights & Compliance).'],
  privacy_jurisdictions_awaiting_owner_review: ['Privacy response windows await owner review (Rights & Compliance).', 'Batas waktu respons privasi menunggu tinjauan owner (Rights & Compliance).'],
};

/** System configuration status: which server integrations are configured (no secrets) and governance work outstanding. */
export const SystemConfigurationView: React.FC = () => {
  const { t, id } = useT();
  const [c, setC] = useState<Config | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const r = await egvoxApi<Config>('/admin/system/configuration'); if (active) setC(r); }
    catch (e) { if (active) setError(errorText(e, t('Unable to load configuration', 'Tidak dapat memuat konfigurasi'))); } })(); return () => { active = false; }; }, [t]);
  if (error) return <section className={card}><Notice error={error} /></section>;
  if (!c) return <LoadingBlock />;
  const g = c.governance;
  return <section className={card}><h2 className="font-bold">{t('System configuration', 'Konfigurasi sistem')}</h2>
    <p className="text-xs text-[var(--egvox-text-muted)]">{c.notice}</p>
    {c.warnings.length ? <ul className="mt-3 space-y-1 rounded-xl border border-amber-300 bg-amber-50 p-3 text-sm text-amber-900">{c.warnings.map((w) => <li key={w}>• {(WARNING_LABEL[w] || [w, w])[id ? 1 : 0]}</li>)}</ul> : null}
    <div className="mt-4 grid gap-4 sm:grid-cols-2">
      <div><p className="text-sm font-semibold">{t('Integrations', 'Integrasi')}</p><ul className="mt-2 space-y-1 text-sm">{Object.entries(c.integrations).map(([k, v]) => <li key={k} className="flex justify-between gap-2">
        <span>{(INTEGRATION_LABEL[k] || [k, k])[id ? 1 : 0]}</span><StatusPill value={v === null ? 'not_applicable' : v ? 'configured' : 'not_configured'} /></li>)}</ul>
        <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{t('Public web URL', 'URL web publik')}: {c.public_web_url}</p></div>
      <div><p className="text-sm font-semibold">{t('Governance', 'Tata kelola')}</p><ul className="mt-2 space-y-1 text-sm">
        <li>{t('Retention policies awaiting review', 'Kebijakan retensi menunggu tinjauan')}: <b>{g.retention_policies?.awaiting_owner_review ?? 0} / {g.retention_policies?.total ?? 0}</b></li>
        <li>{t('Privacy jurisdictions awaiting review', 'Yurisdiksi privasi menunggu tinjauan')}: <b>{g.privacy_jurisdictions?.awaiting_owner_review ?? 0} / {g.privacy_jurisdictions?.total ?? 0}</b></li>
        <li>{t('Operating organizations', 'Organisasi operasional')}: <b>{Object.entries(g.operating_organizations || {}).map(([k, v]) => `${k} ${v}`).join(' · ') || t('none designated', 'belum ditetapkan')}</b></li>
        <li>{t('Fee schedule versions', 'Versi jadwal fee')}: <b>{Object.entries(g.commission_policies || {}).map(([k, v]) => `${k} v${v}`).join(' · ') || t('none published', 'belum diterbitkan')}</b></li>
        <li>{t('Active platform role holders', 'Pemegang peran platform aktif')}: <span className="text-xs">{Object.entries(g.platform_roles || {}).map(([k, v]) => `${k} ${v}`).join(' · ')}</span></li></ul></div></div>
    {c.readiness ? <ReleaseReadiness r={c.readiness} /> : null}
    <div className="mt-4"><p className="text-sm font-semibold">{t('Release checks (verified at the release gate)', 'Pemeriksaan rilis (diverifikasi saat gerbang rilis)')}</p>
      <ul className="mt-2 space-y-1 text-sm">{c.release_checks.map((r) => <li key={r.id} className="flex justify-between gap-2"><span>{r.label}</span><StatusPill value={r.status} /></li>)}</ul></div></section>;
};

/** Phase 21 release readiness: configuration presence only (never secret values) plus a read-only provider credential check. */
const ReleaseReadiness: React.FC<{ r: { items: ReadinessItem[]; ready: number; total: number } }> = ({ r }) => {
  const { t } = useT();
  const [check, setCheck] = useState<Record<string, string>>({}); const [busy, setBusy] = useState('');
  const verify = async (region: 'international' | 'indonesia') => {
    setBusy(region);
    try {
      const res = await post<{ status: string; mode?: string; http_status?: number }>('/admin/system/payment-credentials/verify', { region });
      const label: Record<string, string> = { verified: t('Credentials accepted', 'Kredensial diterima'), not_configured: t('Not configured', 'Belum dikonfigurasi'),
        rejected: t('Rejected by provider', 'Ditolak provider'), unreachable: t('Provider unreachable', 'Provider tidak dapat dihubungi') };
      setCheck((c) => ({ ...c, [region]: (label[res.status] || res.status) + (res.mode ? ` (${res.mode})` : '') + (res.http_status ? ` · HTTP ${res.http_status}` : '') }));
    } catch (e) { setCheck((c) => ({ ...c, [region]: errorText(e, t('Check failed', 'Pemeriksaan gagal')) })); }
    finally { setBusy(''); }
  };
  return <div className="mt-4"><div className="flex flex-wrap items-center justify-between gap-2"><p className="text-sm font-semibold">{t('Release readiness', 'Kesiapan rilis')} · {r.ready}/{r.total}</p>
    <div className="flex flex-wrap gap-2">
      <button type="button" className={secondaryBtn} disabled={!!busy} onClick={() => void verify('international')}>{busy === 'international' ? '…' : t('Verify Stripe keys', 'Verifikasi kunci Stripe')}</button>
      <button type="button" className={secondaryBtn} disabled={!!busy} onClick={() => void verify('indonesia')}>{busy === 'indonesia' ? '…' : t('Verify Midtrans key', 'Verifikasi kunci Midtrans')}</button></div></div>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('Read-only checks: no charge, customer or payout is created. Values are set in Railway, never here.', 'Pemeriksaan read-only: tidak membuat transaksi, pelanggan, atau payout. Nilai diatur di Railway, bukan di sini.')}</p>
    {Object.entries(check).map(([k, v]) => <p key={k} className="mt-1 text-xs"><b>{k === 'international' ? 'Stripe' : 'Midtrans'}:</b> {v}</p>)}
    <ul className="mt-2 divide-y divide-[var(--egvox-border-default)] text-sm">{r.items.map((i) => <li key={i.id} className="py-2">
      <div className="flex justify-between gap-2"><span>{i.detail}</span><StatusPill value={i.status} /></div>
      {i.owner_action ? <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">→ {i.owner_action}</p> : null}</li>)}</ul></div>;
};
