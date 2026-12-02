'use client';
// Phase 16 — Enterprise Dataset Production (Master PRD Phase 16, Scenario E). Every value comes from FastAPI: operating
// organization designation, milestone invoices paid through the regional provider, production funding moved only from
// settled payments, restricted production listings run by the operating organization, enterprise deliveries reviewed
// against milestone gates, enterprise-only acceptance and invoice reconciliation. Enterprises see aggregates only.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { EnterpriseCreditNotes } from './FinanceViews';
import { card, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, statusLabel, StatusPill, toMinor } from './recruitment-ui';

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown, idem = false) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined });
const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const CRITERIA: Record<string, [string, string]> = {
  inventory_complete: ['File inventory complete', 'Inventaris file lengkap'], metadata_complete: ['Metadata complete', 'Metadata lengkap'],
  annotation_complete: ['Annotation output complete', 'Output anotasi lengkap'], rights_manifest_consistent: ['Rights manifest consistent', 'Manifest hak konsisten'],
  license_matches_work_orders: ['License matches the contract', 'Lisensi sesuai kontrak'],
};
const FLAGS: Record<string, [string, string]> = {
  ledger_settlement_mismatch: ['Ledger settlement differs from paid invoices', 'Settlement ledger berbeda dengan invoice lunas'],
  funding_exceeds_settled: ['Funding exceeds settled payments', 'Pendanaan melebihi pembayaran settle'],
  commitments_exceed_funding: ['Commitments exceed production funding', 'Komitmen melebihi dana produksi'],
  invoiced_exceeds_contract: ['Invoiced amount exceeds the contract', 'Jumlah invoice melebihi kontrak'], negative_prepaid: ['Negative prepaid balance', 'Saldo prabayar negatif'],
  credit_exceeds_paid: ['Credit notes exceed paid invoices', 'Credit note melebihi invoice lunas'],
  duplicate_payment: ['An invoice was paid twice; refund the duplicate', 'Invoice dibayar dua kali; refund pembayaran ganda'],
};

type Invoice = { id: string; number: string; milestone_id?: string; milestone_sequence: number; milestone_title: string; currency: string; total_minor: number; status: string;
  due_date: string; paid_at: string | null; overdue: boolean; payment_status: string | null; purchase_order_number?: string | null; project_code?: string; project_title?: string };
type Delivery = { id: string; milestone_sequence: number; milestone_title: string; package_id: string; package_title: string | null; package_version: number | null; file_count: number | null;
  license_terms: Record<string, string>; manifest_sha256: string; status: string; review_due_at: string; review_overdue: boolean; note: string; decision_notes: string | null; submitted_at: string };
type Recon = { currency: string; contract_total_minor: number; invoiced_minor: number; paid_minor: number; ledger_settled_minor: number; funded_net_minor: number; reserved_minor: number;
  committed_minor: number; unreserved_funding_minor: number; revenue_recognized_minor: number; prepaid_unallocated_minor: number; uninvoiced_minor: number; pending_payment_orders: number;
  credited_minor?: number; pending_bank_settlements?: number;
  invoices?: (Invoice & { funded_minor: number; revenue_minor: number | null })[]; flags: string[]; balanced: boolean; code?: string };
type Progress = { production_listings?: number; engagements?: { total: number; active: number }; collection?: { accepted_items: number; rework_items: number; rejected_items: number };
  qa_reviews?: { open: number; finalized: number }; annotation?: { tasks: number; accepted: number }; packages?: Record<string, number>; deliveries?: Record<string, number> };
type Production = { project: { id: string; code: string; status: string; currency: string; budget_minor: number; planned_cost_minor: number; operating_organization_id: string | null };
  operating_organization: string | null; production_listings: { id: string; title: string; status: string }[];
  engagements: { id: string; work_order_code: string; work_order_status: string; public_handle: string | null; work_package_code: string }[];
  invoices: Invoice[]; fundings: { id: string; kind: string; amount_minor: number; reason: string; created_at: string; invoice_number: string }[]; deliveries: Delivery[];
  progress: Progress; reconciliation: Recon | null; permissions: { invoice: boolean; fund: boolean; manage: boolean } };

const Stat: React.FC<{ label: string; value: React.ReactNode }> = ({ label, value }) => <div className={card + ' p-3'}><p className="text-[var(--egvox-text-muted)]">{label}</p><p className="mt-1 text-base font-bold tabular-nums">{value}</p></div>;

const ProgressGrid: React.FC<{ p: Progress }> = ({ p }) => { const { t } = useT();
  return <div className="grid gap-2 sm:grid-cols-4">
    <Stat label={t('Accepted clips (QA)', 'Klip diterima (QA)')} value={p.collection?.accepted_items ?? 0} />
    <Stat label={t('QA batches open / finalized', 'Batch QA terbuka / final')} value={`${p.qa_reviews?.open ?? 0} / ${p.qa_reviews?.finalized ?? 0}`} />
    <Stat label={t('Annotation accepted / tasks', 'Anotasi diterima / tugas')} value={`${p.annotation?.accepted ?? 0} / ${p.annotation?.tasks ?? 0}`} />
    <Stat label={t('Packages delivered', 'Paket terkirim')} value={(p.packages?.delivered ?? 0) + (p.packages?.accepted ?? 0)} /></div>; };

const ReconciliationCard: React.FC<{ r: Recon }> = ({ r }) => { const { t, id, locale } = useT(); const m = (v: number) => formatMinor(v, r.currency, locale);
  return <section className="space-y-2"><div className="flex items-center justify-between"><p className="font-semibold">{t('Invoice reconciliation', 'Rekonsiliasi invoice')}</p>
    <StatusPill value={r.balanced ? 'balanced' : 'needs_attention'} /></div>
    <div className="grid gap-2 sm:grid-cols-4">
      <Stat label={t('Invoiced / contract', 'Ditagih / kontrak')} value={`${m(r.invoiced_minor)} / ${m(r.contract_total_minor)}`} />
      <Stat label={t('Paid (provider or approved bank transfer)', 'Lunas (penyedia atau transfer bank disetujui)')} value={m(r.paid_minor)} />
      <Stat label={t('Credited (credit notes)', 'Dikreditkan (credit note)')} value={m(r.credited_minor ?? 0)} />
      <Stat label={t('Production funding (net)', 'Dana produksi (bersih)')} value={m(r.funded_net_minor)} />
      <Stat label={t('Reserved + committed', 'Dicadangkan + komitmen')} value={m(r.reserved_minor + r.committed_minor)} />
      <Stat label={t('Unreserved funding', 'Dana belum dicadangkan')} value={m(r.unreserved_funding_minor)} />
      <Stat label={t('Recognised revenue', 'Pendapatan diakui')} value={m(r.revenue_recognized_minor)} />
      <Stat label={t('Prepaid, unallocated', 'Prabayar belum dialokasikan')} value={m(r.prepaid_unallocated_minor)} />
      <Stat label={t('Pending payments', 'Pembayaran tertunda')} value={r.pending_payment_orders} /></div>
    {r.flags.length > 0 && <ul className="rounded-lg border border-[#C43D3D] p-2 text-[#C43D3D]">{r.flags.map((f) => <li key={f}>{(id ? FLAGS[f]?.[1] : FLAGS[f]?.[0]) || f}</li>)}</ul>}</section>; };

// ------------------------------------------------------------------------------------------- PM / finance panel
export const ProductionPanel: React.FC<{ projectId: string; milestones: { id?: string; sequence: number; title: string; amount_minor: number; status: string }[] }> = ({ projectId, milestones }) => {
  const { t, locale } = useT();
  const [d, setD] = useState<Production | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [amount, setAmount] = useState<Record<string, string>>({}); const [reason, setReason] = useState('');
  const load = useCallback(async () => setD(await egvoxApi<Production>(`/official/projects/${projectId}/production`)), [projectId]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load production', 'Tidak dapat memuat produksi'))); } })(); return () => { active = false; }; }, [load, t]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  if (!d) return <div className="mt-2"><Notice error={error} />{!error && <LoadingBlock />}</div>;
  const cur = d.project.currency; const m = (v: number) => formatMinor(v, cur, locale); const perms = d.permissions;
  return <div className="space-y-3 border-t border-[var(--egvox-border-default)] pt-3">
    <p className="text-sm font-bold">{t('Enterprise production', 'Produksi enterprise')}</p>
    <Notice error={error} notice={notice} />
    <section className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
      <span>{t('Operating organization', 'Organisasi operasional')}: <span className="font-semibold">{d.operating_organization || t('not assigned', 'belum ditetapkan')}</span>
        {d.production_listings.length > 0 && <span className="block text-[var(--egvox-text-muted)]">{t('Restricted production listings', 'Listing produksi terbatas')}: {d.production_listings.map((l) => `${l.title} (${statusLabel(l.status, locale)})`).join(', ')}</span>}</span>
      {!d.project.operating_organization_id && perms.manage && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/projects/${projectId}/operating-organization`, {}), t('Operating organization assigned.', 'Organisasi operasional ditetapkan.'))}>{t('Assign operating organization', 'Tetapkan organisasi operasional')}</button>}</section>
    <ProgressGrid p={d.progress || {}} />

    <section><p className="font-semibold">{t('Milestone invoices', 'Invoice milestone')}</p>
      <div className="mt-1 space-y-1">{milestones.map((ms) => { const inv = d.invoices.find((i) => i.milestone_sequence === ms.sequence && i.status !== 'void');
        return <div key={ms.sequence} className="rounded-lg border border-[var(--egvox-border-default)] p-2">
          <div className="flex flex-wrap items-center justify-between gap-2"><span>{ms.sequence}. {ms.title} · <span className="tabular-nums">{m(ms.amount_minor)}</span>{inv ? ` · ${inv.number}` : ''}{inv?.overdue ? ` · ${t('overdue', 'terlambat')}` : ''}</span>
            <span className="flex items-center gap-2">{inv ? <StatusPill value={inv.status} /> : perms.invoice && ms.id && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/official/milestones/${ms.id}/invoice`, { due_in_days: 14 }), t('Invoice issued.', 'Invoice diterbitkan.'))}>{t('Issue invoice', 'Terbitkan invoice')}</button>}
              {inv?.status === 'issued' && perms.invoice && <button type="button" disabled={busy || reason.trim().length < 5} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/official/invoices/${inv.id}/void`, { reason }), t('Invoice voided.', 'Invoice dibatalkan.'))}>{t('Void', 'Batalkan')}</button>}</span></div>
          {inv?.status === 'paid' && perms.fund && <div className="mt-2 flex flex-wrap items-center gap-2"><input value={amount[inv.id] || ''} onChange={(e) => setAmount({ ...amount, [inv.id]: e.target.value })} inputMode="decimal" className={input + ' mt-0 max-w-[160px]'} placeholder={cur} />
            <button type="button" disabled={busy || !toMinor(amount[inv.id] || '', cur)} className={secondaryBtn} onClick={() => void act(() => post(`/official/invoices/${inv.id}/fundings`, { amount_minor: toMinor(amount[inv.id] || '', cur) }, true), t('Production funded from settled payment.', 'Produksi didanai dari pembayaran settle.'))}>{t('Fund production', 'Danai produksi')}</button>
            <button type="button" disabled={busy || !toMinor(amount[inv.id] || '', cur) || reason.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/official/invoices/${inv.id}/releases`, { amount_minor: toMinor(amount[inv.id] || '', cur), reason }, true), t('Unused funding released.', 'Dana yang tidak terpakai dikembalikan.'))}>{t('Release unused', 'Kembalikan sisa')}</button></div>}
        </div>; })}</div>
      {(perms.invoice || perms.fund) && <input value={reason} onChange={(e) => setReason(e.target.value)} className={input} placeholder={t('Reason (for voiding or releasing funding)', 'Alasan (untuk membatalkan invoice atau mengembalikan dana)')} />}
      <p className="mt-1 text-[11px] text-[var(--egvox-text-muted)]">{t('Production is funded only from provider-settled invoice payments, within the cost plan. Pending payments are not settled funds.', 'Produksi hanya didanai dari pembayaran invoice yang sudah settle di penyedia, dalam batas rencana biaya. Pembayaran tertunda bukan dana settle.')}</p></section>

    {d.fundings.length > 0 && <section><p className="font-semibold">{t('Funding movements', 'Pergerakan dana')}</p>{d.fundings.map((f) => <p key={f.id}>{new Date(f.created_at).toLocaleDateString(locale)} · {f.invoice_number} · {f.kind === 'funding' ? t('funding', 'pendanaan') : t('release', 'pengembalian')} · <span className="tabular-nums">{m(f.amount_minor)}</span>{f.reason ? ` · ${f.reason}` : ''}</p>)}</section>}
    {d.engagements.length > 0 && <section><p className="font-semibold">{t('Binding engagements', 'Keterlibatan mengikat')}</p>{d.engagements.map((e) => <p key={e.id}>{e.work_package_code} · {e.work_order_code} · @{e.public_handle} · {statusLabel(e.work_order_status, locale)}</p>)}</section>}

    <section><p className="font-semibold">{t('Enterprise deliveries', 'Pengiriman enterprise')}</p>
      {!d.deliveries.length && <p className="text-[var(--egvox-text-muted)]">{t('No delivery submitted yet. The operating organization submits delivered packages when a gate is ready for review.', 'Belum ada pengiriman. Organisasi operasional mengajukan paket terkirim saat gate siap ditinjau.')}</p>}
      {d.deliveries.map((v) => <div key={v.id} className="mt-1 flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
        <span>{t('Gate', 'Gate')} {v.milestone_sequence} · {v.package_title ?? v.package_id.slice(0, 8)}{v.package_version ? ` v${v.package_version}` : ''} · {t('review by', 'review sebelum')} {new Date(v.review_due_at).toLocaleDateString(locale)}{v.decision_notes ? ` · ${v.decision_notes}` : ''}</span>
        <span className="flex items-center gap-2"><StatusPill value={v.status} />{v.status === 'submitted' && perms.manage && <button type="button" disabled={busy || reason.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/official/deliveries/${v.id}/withdraw`, { reason }), t('Delivery withdrawn.', 'Pengiriman ditarik.'))}>{t('Withdraw', 'Tarik')}</button>}</span></div>)}</section>

    {d.reconciliation && <ReconciliationCard r={d.reconciliation} />}
  </div>;
};

// ------------------------------------------------------------------------------------------- finance overview
export const FinanceReconciliationOverview: React.FC = () => {
  const { t, locale } = useT();
  const [data, setData] = useState<{ items: Recon[]; totals: Record<string, Record<string, number>>; unbalanced: number } | null>(null);
  useEffect(() => { let active = true; void egvoxApi<NonNullable<typeof data>>('/official/finance/reconciliation').then((r) => { if (active) setData(r); }).catch(() => { if (active) setData(null); }); return () => { active = false; }; }, []);
  if (!data || !data.items.length) return null;
  return <section className={card}><h2 className="font-bold">{t('Enterprise invoice reconciliation', 'Rekonsiliasi invoice enterprise')}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{data.unbalanced ? t(`${data.unbalanced} project(s) need attention.`, `${data.unbalanced} project perlu perhatian.`) : t('All projects reconcile.', 'Semua project terekonsiliasi.')}</p>
    <div className="mt-2 space-y-1 text-xs">{data.items.map((r) => <div key={r.code} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
      <span>{r.code} · {t('paid', 'lunas')} {formatMinor(r.paid_minor, r.currency, locale)} · {t('funded', 'didanai')} {formatMinor(r.funded_net_minor, r.currency, locale)} · {t('revenue', 'pendapatan')} {formatMinor(r.revenue_recognized_minor, r.currency, locale)}</span>
      <StatusPill value={r.balanced ? 'balanced' : 'needs_attention'} /></div>)}</div></section>;
};

// ------------------------------------------------------------------------------------------- enterprise portal
type Member = { user_id: string; display_name: string | null; role_id: string };
type PackageFile = { id: string; file_name: string; size_bytes: number; duration_ms: number | null; rights_status: string };

const DeliveryReview: React.FC<{ d: Delivery; orgId: string; canDecide: boolean; members: Member[]; onChanged: () => void }> = ({ d, orgId, canDecide, members, onChanged }) => {
  const { t, id, locale } = useT();
  const [crit, setCrit] = useState<Record<string, boolean>>(Object.fromEntries(Object.keys(CRITERIA).map((k) => [k, true]))); const [notes, setNotes] = useState('');
  const [files, setFiles] = useState<PackageFile[] | null>(null); const [myGrant, setMyGrant] = useState<string | null>(null); const [grantee, setGrantee] = useState(''); const [basis, setBasis] = useState('');
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const loadFiles = useCallback(async () => { const p = await egvoxApi<{ files: PackageFile[]; my_grant_id: string | null }>(`/delivery/packages/${d.package_id}`); setFiles(p.files || []); setMyGrant(p.my_grant_id); }, [d.package_id]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await loadFiles(); } catch { if (active) setFiles([]); } })(); return () => { active = false; }; }, [loadFiles]);
  const act = async (fn: () => Promise<unknown>, ok: string, refresh = true) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await loadFiles(); if (refresh) onChanged(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  const allMet = Object.values(crit).every(Boolean);
  const download = async (fileId: string) => { setError(''); try { const r = await post<{ url: string }>(`/delivery/packages/${d.package_id}/files/${fileId}/download-url`, {}); window.open(r.url, '_blank', 'noopener'); }
    catch (e) { setError(errorText(e, t('Download not authorized', 'Unduhan tidak diizinkan'))); } };
  return <div className="space-y-2 rounded-lg border border-[var(--egvox-border-default)] p-3 text-xs">
    <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{t('Gate', 'Gate')} {d.milestone_sequence} · {d.milestone_title} · {d.package_title} v{d.package_version}</span><StatusPill value={d.status} /></div>
    <p className="text-[var(--egvox-text-muted)]">{d.file_count} {t('files', 'file')} · {d.license_terms?.license} · {d.license_terms?.territory} · {t('review by', 'review sebelum')} {new Date(d.review_due_at).toLocaleDateString(locale)}{d.review_overdue ? ` · ${t('review window passed', 'batas review terlewati')}` : ''}</p>
    <p className="break-all font-mono text-[10px] text-[var(--egvox-text-muted)]">{t('Manifest', 'Manifest')} SHA-256 {d.manifest_sha256}</p>
    {d.note && <p>{d.note}</p>}
    <Notice error={error} notice={notice} />
    <div className="flex flex-wrap gap-2">{['dataset', 'inventory', 'metadata', 'annotation', 'rights'].map((k) => <a key={k} className={secondaryBtn} href={`/api/v1/delivery/packages/${d.package_id}/manifests/${k}`}>{k} {t('manifest', 'manifest')}</a>)}</div>
    {files && files.length > 0 && <div className="space-y-1">{files.map((f) => <div key={f.id} className="flex flex-wrap items-center justify-between gap-2"><span>{f.file_name} · {(f.size_bytes / 1048576).toFixed(1)} MB</span>
      {myGrant ? <button type="button" className={secondaryBtn} onClick={() => void download(f.id)}>{t('Download', 'Unduh')}</button> : null}</div>)}
      {!myGrant && <p className="text-[var(--egvox-text-muted)]">{t('Downloads need a time-boxed grant from an enterprise owner.', 'Unduhan memerlukan izin berbatas waktu dari enterprise owner.')}</p>}</div>}
    {canDecide && ['submitted', 'accepted'].includes(d.status) && <div className="flex flex-wrap items-center gap-2"><select value={grantee} onChange={(e) => setGrantee(e.target.value)} className={input + ' mt-0 max-w-xs'}>
      <option value="">{t('Grant download access to…', 'Beri akses unduh ke…')}</option>{members.map((u) => <option key={u.user_id} value={u.user_id}>{u.display_name || u.user_id.slice(0, 8)} · {statusLabel(u.role_id, locale)}</option>)}</select>
      <input value={basis} maxLength={500} onChange={(e) => setBasis(e.target.value)} className={input + ' mt-0 max-w-xs'} placeholder={t('Cross-border transfer basis (if required)', 'Dasar transfer lintas negara (jika diwajibkan)')} />
      <button type="button" disabled={busy || !grantee} className={secondaryBtn} onClick={() => void act(() => post(`/enterprise/deliveries/${d.id}/grants`, { grantee_user_id: grantee, expires_in_days: 7, max_downloads: 20, transfer_basis: basis.trim() || null }), t('Download access granted for 7 days.', 'Akses unduh diberikan selama 7 hari.'), false)}>{t('Grant 7 days', 'Beri 7 hari')}</button></div>}
    {canDecide && d.status === 'submitted' && <div className="space-y-1 rounded-lg bg-[var(--egvox-bg-subtle)] p-2">
      <p className="font-semibold">{t('Acceptance criteria', 'Kriteria penerimaan')}</p>
      {Object.entries(CRITERIA).map(([k, v]) => <label key={k} className="flex items-center gap-2"><input type="checkbox" checked={crit[k]} onChange={(e) => setCrit({ ...crit, [k]: e.target.checked })} />{id ? v[1] : v[0]}</label>)}
      <textarea value={notes} onChange={(e) => setNotes(e.target.value)} rows={2} className={input} placeholder={t('Notes (required when requesting changes)', 'Catatan (wajib saat meminta perubahan)')} />
      <div className="flex flex-wrap gap-2"><button type="button" disabled={busy || !allMet} className={primaryBtn} onClick={() => void act(() => post(`/enterprise/deliveries/${d.id}/decision`, { decision: 'accepted', notes, criteria_results: Object.entries(crit).map(([criterion, met]) => ({ criterion, met })) }, true), t('Delivery accepted; milestone gate accepted.', 'Pengiriman diterima; milestone gate diterima.'))}>{t('Accept delivery', 'Terima pengiriman')}</button>
        <button type="button" disabled={busy || allMet || notes.trim().length < 10} className={secondaryBtn} onClick={() => void act(() => post(`/enterprise/deliveries/${d.id}/decision`, { decision: 'changes_requested', notes, criteria_results: Object.entries(crit).map(([criterion, met]) => ({ criterion, met })) }, true), t('Changes requested.', 'Perubahan diminta.'))}>{t('Request changes', 'Minta perubahan')}</button></div>
      <p className="text-[11px] text-[var(--egvox-text-muted)]">{t('Mark every criterion that is met. Accepting requires all criteria; uncheck the unmet ones to request changes.', 'Tandai setiap kriteria yang terpenuhi. Menerima memerlukan semua kriteria; hapus centang kriteria yang belum terpenuhi untuk meminta perubahan.')}</p></div>}
    {d.decision_notes && <p>{t('Decision notes', 'Catatan keputusan')}: {d.decision_notes}</p>}
  </div>;
};

export const EnterpriseProductionPanel: React.FC<{ projectId: string; projectCode: string; orgId: string }> = ({ projectId, projectCode, orgId }) => {
  const { t, locale } = useT();
  const [progress, setProgress] = useState<{ milestones: { sequence: number; title: string; status: string; amount_minor: number }[]; progress: Progress; billing: { invoiced_minor: number; paid_minor: number; overdue: number }; notice: string; project: { currency: string } } | null>(null);
  const [invoices, setInvoices] = useState<{ items: Invoice[]; can_pay: boolean; notice: string } | null>(null);
  const [deliveries, setDeliveries] = useState<{ items: Delivery[]; can_decide: boolean } | null>(null); const [members, setMembers] = useState<Member[]>([]);
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => {
    const [p, i, d] = await Promise.all([egvoxApi<NonNullable<typeof progress>>(`/enterprise/projects/${projectId}/progress`), egvoxApi<NonNullable<typeof invoices>>(`/enterprise/organizations/${orgId}/invoices`),
      egvoxApi<NonNullable<typeof deliveries>>(`/enterprise/projects/${projectId}/deliveries`)]);
    setProgress(p); setInvoices({ ...i, items: i.items.filter((x) => x.project_code === projectCode) }); setDeliveries(d);
    if (d.can_decide) setMembers((await egvoxApi<{ items: Member[] }>(`/enterprise/organizations/${orgId}/members`).catch(() => ({ items: [] }))).items);
  }, [projectId, orgId, projectCode]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load production progress', 'Tidak dapat memuat progres produksi'))); } })(); return () => { active = false; }; }, [load, t]);
  const pay = async (inv: Invoice) => { setError(''); setNotice(''); try { const r = await post<{ checkout_url: string | null; notice: string }>(`/enterprise/invoices/${inv.id}/checkout`, {}, true);
    if (r.checkout_url) window.location.assign(r.checkout_url); else { setNotice(r.notice); await load(); } } catch (e) { setError(errorText(e, t('Payment could not start', 'Pembayaran tidak dapat dimulai'))); } };
  if (!progress) return <div className="mt-2"><Notice error={error} />{!error && <LoadingBlock />}</div>;
  const cur = progress.project.currency; const m = (v: number) => formatMinor(v, cur, locale);
  return <div className="space-y-3 text-xs">
    <Notice error={error} notice={notice} />
    <ProgressGrid p={progress.progress || {}} />
    <p className="text-[var(--egvox-text-muted)]">{progress.notice}</p>
    <section><p className="font-semibold">{t('Milestones', 'Milestone')}</p>{progress.milestones.map((ms) => <p key={ms.sequence} className="flex justify-between gap-2"><span>{ms.sequence}. {ms.title} · <span className="tabular-nums">{m(ms.amount_minor)}</span></span><StatusPill value={ms.status} /></p>)}</section>
    <section><p className="font-semibold">{t('Invoices', 'Invoice')} · {t('paid', 'lunas')} {m(progress.billing.paid_minor)} / {m(progress.billing.invoiced_minor)}</p>
      {!invoices?.items.length && <p className="text-[var(--egvox-text-muted)]">{t('No invoice issued yet.', 'Belum ada invoice yang diterbitkan.')}</p>}
      {invoices?.items.map((inv) => <div key={inv.id} className="mt-1 flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
        <span>{inv.number} · {t('milestone', 'milestone')} {inv.milestone_sequence} · <span className="tabular-nums">{m(inv.total_minor)}</span> · {t('due', 'jatuh tempo')} {inv.due_date}{inv.purchase_order_number ? ` · PO ${inv.purchase_order_number}` : ''}{inv.overdue ? ` · ${t('overdue', 'terlambat')}` : ''}</span>
        <span className="flex items-center gap-2"><StatusPill value={inv.payment_status === 'pending_provider' && inv.status === 'issued' ? 'pending_provider' : inv.status} />
          {invoices.can_pay && inv.status === 'issued' && inv.payment_status !== 'pending_provider' && <button type="button" className={primaryBtn} onClick={() => void pay(inv)}>{t('Pay invoice', 'Bayar invoice')}</button>}</span></div>)}
      {invoices?.notice && <p className="mt-1 text-[11px] text-[var(--egvox-text-muted)]">{invoices.notice}</p>}</section>
    <section className="space-y-2"><p className="font-semibold">{t('Deliveries', 'Pengiriman')}</p>
      {!deliveries?.items.length && <p className="text-[var(--egvox-text-muted)]">{t('No delivery yet. EgvoX submits dataset packages when a milestone gate is ready for your review.', 'Belum ada pengiriman. EgvoX mengajukan paket dataset saat milestone gate siap Anda review.')}</p>}
      {deliveries?.items.map((d) => <DeliveryReview key={d.id} d={d} orgId={orgId} canDecide={deliveries.can_decide} members={members} onChanged={() => void load()} />)}</section>
  </div>;
};

// ------------------------------------------------------------------------------------------- operating org submits a delivery
export const EnterpriseDeliverySubmit: React.FC<{ packageId: string; orgId: string; onDone: () => void }> = ({ packageId, orgId, onDone }) => {
  const { t } = useT();
  const [projects, setProjects] = useState<{ id: string; code: string; title: string; milestones: { id: string; sequence: number; title: string; status: string }[] }[] | null>(null);
  const [milestone, setMilestone] = useState(''); const [note, setNote] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  useEffect(() => { let active = true; void egvoxApi<{ items: NonNullable<typeof projects>; operating: boolean }>(`/vendor/organizations/${orgId}/official-projects`)
    .then((r) => { if (active) setProjects(r.operating ? r.items : []); }).catch(() => { if (active) setProjects([]); }); return () => { active = false; }; }, [orgId]);
  if (!projects || !projects.length) return null;
  const ready = projects.flatMap((p) => p.milestones.filter((ms) => ms.status === 'ready_for_review').map((ms) => ({ ...ms, label: `${p.code} · ${ms.sequence}. ${ms.title}` })));
  const submit = async () => { setError(''); try { await post(`/delivery/packages/${packageId}/enterprise-delivery`, { milestone_id: milestone, note }); setNotice(t('Delivery submitted to the enterprise for review.', 'Pengiriman diajukan ke enterprise untuk direview.')); onDone(); }
    catch (e) { setError(errorText(e, t('Submission failed', 'Pengajuan gagal'))); } };
  return <div className="mt-2 space-y-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-2 text-xs"><p className="font-semibold">{t('Submit to the enterprise (Official Project)', 'Ajukan ke enterprise (Official Project)')}</p>
    <Notice error={error} notice={notice} />
    {!ready.length ? <p className="text-[var(--egvox-text-muted)]">{t('No milestone gate is ready for review yet.', 'Belum ada milestone gate yang siap direview.')}</p> : <>
      <select value={milestone} onChange={(e) => setMilestone(e.target.value)} className={input + ' mt-0'}><option value="">{t('Milestone gate', 'Milestone gate')}</option>{ready.map((ms) => <option key={ms.id} value={ms.id}>{ms.label}</option>)}</select>
      <input value={note} onChange={(e) => setNote(e.target.value)} className={input + ' mt-0'} placeholder={t('Note for the enterprise (optional)', 'Catatan untuk enterprise (opsional)')} />
      <button type="button" disabled={!milestone} className={primaryBtn} onClick={() => void submit()}>{t('Submit delivery', 'Ajukan pengiriman')}</button></>}</div>;
};

// ------------------------------------------------------------------------------------------- super admin designation
export const OperatingOrganizationsAdmin: React.FC = () => {
  const { t, locale } = useT();
  const [data, setData] = useState<{ items: { id: string; legal_name: string; currency: string; status: string; reason: string; created_at: string }[]; candidates: { id: string; legal_name: string; country_code: string; currency: string }[] } | null>(null);
  const [form, setForm] = useState({ organization_id: '', reason: '' }); const [retireReason, setRetireReason] = useState(''); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => { try { setData(await egvoxApi('/admin/official/operating-organizations')); } catch (e) { setError(errorText(e, t('Unable to load operating organizations', 'Tidak dapat memuat organisasi operasional'))); } }, [t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } };
  if (!data) return <section className={card}><Notice error={error} />{!error && <LoadingBlock />}</section>;
  const cand = data.candidates.find((c) => c.id === form.organization_id);
  return <section className={card}><h2 className="font-bold">{t('Official Project operating organization', 'Organisasi operasional Official Project')}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('EgvoX\'s own approved vendor organization runs Official Project production. One active designation per settlement currency; it is funded only from settled enterprise invoice payments.', 'Organisasi vendor EgvoX yang disetujui menjalankan produksi Official Project. Satu penetapan aktif per mata uang settlement; hanya didanai dari pembayaran invoice enterprise yang sudah settle.')}</p>
    <Notice error={error} notice={notice} />
    <div className="mt-3 space-y-1 text-xs">{!data.items.length && <p className="text-[var(--egvox-text-muted)]">{t('No designation yet.', 'Belum ada penetapan.')}</p>}
      {data.items.map((d) => <div key={d.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-[var(--egvox-border-default)] p-2">
        <span>{d.legal_name} · {d.currency} · {new Date(d.created_at).toLocaleDateString(locale)} · {d.reason}</span>
        <span className="flex items-center gap-2"><StatusPill value={d.status} />{d.status === 'active' && <button type="button" disabled={retireReason.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/admin/official/operating-organizations/${d.id}/retire`, { reason: retireReason }), t('Designation retired.', 'Penetapan dinonaktifkan.'))}>{t('Retire', 'Nonaktifkan')}</button>}</span></div>)}
      {data.items.some((d) => d.status === 'active') && <input value={retireReason} onChange={(e) => setRetireReason(e.target.value)} className={input} placeholder={t('Reason to retire', 'Alasan menonaktifkan')} />}</div>
    <div className="mt-3 grid gap-2 sm:grid-cols-[1fr_1fr_auto]"><select value={form.organization_id} onChange={(e) => setForm({ ...form, organization_id: e.target.value })} className={input + ' mt-0'}>
      <option value="">{t('Approved vendor with billing profile', 'Vendor disetujui dengan profil penagihan')}</option>{data.candidates.map((c) => <option key={c.id} value={c.id}>{c.legal_name} · {c.country_code} · {c.currency}</option>)}</select>
      <input value={form.reason} onChange={(e) => setForm({ ...form, reason: e.target.value })} className={input + ' mt-0'} placeholder={t('Reason', 'Alasan')} />
      <button type="button" disabled={!cand || form.reason.trim().length < 5} className={primaryBtn} onClick={() => void act(() => post('/admin/official/operating-organizations', { organization_id: form.organization_id, currency: cand?.currency, reason: form.reason }), t('Operating organization designated.', 'Organisasi operasional ditetapkan.'))}>{t('Designate', 'Tetapkan')}</button></div></section>;
};

// ------------------------------------------------------------------------------------------- enterprise billing (all projects)
export const EnterpriseInvoicesView: React.FC<{ orgLoader: () => Promise<{ id: string } | null> }> = ({ orgLoader }) => {
  const { t, locale } = useT();
  const [data, setData] = useState<{ items: Invoice[]; can_pay: boolean; notice: string } | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [orgId, setOrgId] = useState<string | null>(null);
  const load = useCallback(async () => { const o = await orgLoader(); if (!o) { setData({ items: [], can_pay: false, notice: '' }); return; }
    setOrgId(o.id); setData(await egvoxApi(`/enterprise/organizations/${o.id}/invoices`)); }, [orgLoader]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) { setError(errorText(e, t('Unable to load invoices', 'Tidak dapat memuat invoice'))); setData({ items: [], can_pay: false, notice: '' }); } } })(); return () => { active = false; }; }, [load, t]);
  const pay = async (inv: Invoice) => { setError(''); setNotice(''); try { const r = await post<{ checkout_url: string | null; notice: string }>(`/enterprise/invoices/${inv.id}/checkout`, {}, true);
    if (r.checkout_url) window.location.assign(r.checkout_url); else { setNotice(r.notice); await load(); } } catch (e) { setError(errorText(e, t('Payment could not start', 'Pembayaran tidak dapat dimulai'))); } };
  if (!data) return <LoadingBlock />;
  return <section className={card}><h2 className="font-bold">{t('Invoices & billing', 'Invoice & penagihan')}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{data.notice || t('Milestone invoices for your Official Projects appear here.', 'Invoice milestone untuk Official Project Anda tampil di sini.')}</p>
    <Notice error={error} notice={notice} />
    {!data.items.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No invoice yet.', 'Belum ada invoice.')}</p>}
    <div className="mt-3 space-y-2 text-sm">{data.items.map((inv) => <div key={inv.id} className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3">
      <span><span className="font-semibold">{inv.number}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{inv.project_code} · {t('milestone', 'milestone')} {inv.milestone_sequence} · {inv.milestone_title} · {t('due', 'jatuh tempo')} {inv.due_date}{inv.purchase_order_number ? ` · PO ${inv.purchase_order_number}` : ''}{inv.overdue ? ` · ${t('overdue', 'terlambat')}` : ''}</span></span>
      <span className="flex items-center gap-2"><span className="tabular-nums font-semibold">{formatMinor(inv.total_minor, inv.currency, locale)}</span><StatusPill value={inv.payment_status === 'pending_provider' && inv.status === 'issued' ? 'pending_provider' : inv.status} />
        {data.can_pay && inv.status === 'issued' && inv.payment_status !== 'pending_provider' && <button type="button" className={primaryBtn} onClick={() => void pay(inv)}>{t('Pay invoice', 'Bayar invoice')}</button>}</span></div>)}</div>
    {orgId ? <div className="mt-4"><EnterpriseCreditNotes organizationId={orgId} /></div> : null}</section>;
};
