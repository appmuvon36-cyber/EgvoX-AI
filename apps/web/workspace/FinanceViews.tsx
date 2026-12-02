'use client';
// Phase 17 — Enterprise invoice finance console (credit notes, refunds, dual-control bank-transfer settlement) and the
// enterprise credit note list. Uses the existing Web PWA visual language; every rule is enforced by the FastAPI backend.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill, toMinor } from './recruitment-ui';

const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown, idem = false) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined });

/** SHA-256 of a local bank statement or transfer receipt; the file itself never leaves the browser. */
async function fileSha256(file: File): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
  return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

type InvoiceRow = { id: string; number: string; project_code: string; organization_name: string; currency: string; total_minor: number; status: string; due_date: string;
  paid_at: string | null; overdue: boolean; settlement_method: 'provider' | 'bank_transfer' | null; credited_minor: number; bank_settlement_pending: boolean };
type CreditNote = { id: string; number: string; amount_minor: number; revenue_reversed_minor: number; reason: string; refund_method: string; status: string; bank_reference: string | null;
  failure_reason: string | null; issued_at: string; completed_at: string | null; issued_by_me: boolean; refund_status: string | null };
type Settlement = { id: string; amount_minor: number; bank_reference: string; value_date: string; evidence_sha256: string; notes: string; status: string; recorded_at: string;
  decided_at: string | null; decision_reason: string | null; recorded_by_me: boolean };
type Detail = { invoice: InvoiceRow & { region: string }; position: { creditable_minor: number; funded_net_minor: number; revenue_recognized_minor: number; revenue_reversed_minor: number;
  credited_minor: number; prepaid_unallocated_minor: number; refund_method: string | null }; credit_notes: CreditNote[]; bank_settlements: Settlement[];
  payment_orders: { id: string; provider: string; provider_order_id: string; status: string }[]; permissions: { credit_note: boolean; settlement: boolean }; notice: string };
type QueueItem = { id: string; invoice_id: string; invoice_number: string; organization_name: string; currency: string; amount_minor: number; bank_reference: string; value_date: string;
  evidence_sha256: string; status: string; recorded_at: string; recorded_by_me: boolean };

const EvidenceInput: React.FC<{ value: string; onChange: (sha: string) => void }> = ({ value, onChange }) => { const { t } = useT();
  return <label className="block text-xs">{t('Bank statement or receipt (fingerprinted locally, not uploaded)', 'Rekening koran atau bukti transfer (sidik dihitung lokal, tidak diunggah)')}
    <input type="file" className={input} onChange={async (e) => { const f = e.target.files?.[0]; onChange(f ? await fileSha256(f) : ''); }} />
    {value ? <span className="mt-1 block break-all font-mono text-[10px] text-[var(--egvox-text-muted)]">SHA-256 {value}</span> : null}</label>; };

const InvoiceFinance: React.FC<{ invoiceId: string; onChanged: () => void }> = ({ invoiceId, onChanged }) => {
  const { t, locale } = useT();
  const [d, setD] = useState<Detail | null>(null);
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [amount, setAmount] = useState(''); const [reason, setReason] = useState('');
  const [bank, setBank] = useState({ reference: '', valueDate: '', sha: '', notes: '' });
  const [refund, setRefund] = useState<Record<string, { reference: string; sha: string; cancel: string }>>({});
  const load = useCallback(async () => setD(await egvoxApi<Detail>(`/admin/finance/enterprise-invoices/${invoiceId}`)), [invoiceId]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load the invoice', 'Tidak dapat memuat invoice'))); } })(); return () => { active = false; }; }, [load, t]);
  const run = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); onChanged(); }
    catch (e) { setError(errorText(e, t('The request failed', 'Permintaan gagal'))); } finally { setBusy(false); } };
  if (!d) return error ? <Notice error={error} /> : <LoadingBlock />;
  const cur = d.invoice.currency; const m = (v: number) => formatMinor(v, cur, locale);
  const creditMinor = toMinor(amount, cur);
  return <div className="mt-3 space-y-3 border-t pt-3 text-sm">
    {error ? <Notice error={error} /> : null}{notice ? <Notice notice={notice} /> : null}
    {d.invoice.status === 'paid' ? <div className="grid gap-2 text-xs sm:grid-cols-4">
      <p>{t('Creditable', 'Dapat dikreditkan')}<br /><b className="tabular-nums">{m(d.position.creditable_minor)}</b></p>
      <p>{t('Drawn into production', 'Ditarik ke produksi')}<br /><b className="tabular-nums">{m(d.position.funded_net_minor)}</b></p>
      <p>{t('Recognised revenue', 'Pendapatan diakui')}<br /><b className="tabular-nums">{m(d.position.revenue_recognized_minor - d.position.revenue_reversed_minor)}</b></p>
      <p>{t('Credited', 'Dikreditkan')}<br /><b className="tabular-nums">{m(d.position.credited_minor)}</b></p></div> : null}
    {d.credit_notes.length ? <ul className="space-y-2">{d.credit_notes.map((c) => <li key={c.id} className="rounded-xl border p-3">
      <div className="flex flex-wrap items-center justify-between gap-2"><span className="font-semibold">{c.number} · {m(c.amount_minor)}</span><StatusPill value={c.status} /></div>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{c.refund_method === 'provider' ? t('Refund through the payment provider', 'Refund melalui penyedia pembayaran') : t('Refund by bank transfer', 'Refund melalui transfer bank')}
        {c.revenue_reversed_minor ? ' · ' + t(`revenue reversed ${m(c.revenue_reversed_minor)}`, `pendapatan dibalik ${m(c.revenue_reversed_minor)}`) : ''} · {c.reason}</p>
      {c.failure_reason ? <p className="mt-1 text-xs text-red-600">{c.failure_reason}</p> : null}
      {c.refund_method === 'bank_transfer' && c.status === 'refund_pending' && d.permissions.settlement ? (c.issued_by_me
        ? <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{t('Dual control: another finance operator confirms this bank refund.', 'Kontrol ganda: operator finance lain mengonfirmasi refund bank ini.')}</p>
        : <div className="mt-2 grid gap-2 sm:grid-cols-2">
          <label className="text-xs">{t('Outgoing bank reference', 'Referensi transfer keluar')}<input className={input} value={refund[c.id]?.reference || ''} onChange={(e) => setRefund({ ...refund, [c.id]: { ...(refund[c.id] || { sha: '', cancel: '' }), reference: e.target.value } })} /></label>
          <EvidenceInput value={refund[c.id]?.sha || ''} onChange={(sha) => setRefund({ ...refund, [c.id]: { ...(refund[c.id] || { reference: '', cancel: '' }), sha } })} />
          <button className={primaryBtn} disabled={busy || !refund[c.id]?.reference || !refund[c.id]?.sha}
            onClick={() => run(() => post(`/admin/finance/credit-notes/${c.id}/confirm-bank-refund`, { bank_reference: refund[c.id].reference, evidence_sha256: refund[c.id].sha }), t('Bank refund confirmed.', 'Refund bank dikonfirmasi.'))}>
            {t('Confirm bank refund', 'Konfirmasi refund bank')}</button>
          <div className="flex gap-2"><input className={input} placeholder={t('Cancellation reason', 'Alasan pembatalan')} value={refund[c.id]?.cancel || ''} onChange={(e) => setRefund({ ...refund, [c.id]: { ...(refund[c.id] || { reference: '', sha: '' }), cancel: e.target.value } })} />
            <button className={secondaryBtn} disabled={busy || (refund[c.id]?.cancel || '').trim().length < 5}
              onClick={() => run(() => post(`/admin/finance/credit-notes/${c.id}/cancel`, { reason: refund[c.id].cancel }), t('Bank refund canceled and reversed.', 'Refund bank dibatalkan dan dibalik.'))}>{t('Cancel', 'Batalkan')}</button></div>
        </div>) : null}
    </li>)}</ul> : null}
    {d.invoice.status === 'paid' && d.permissions.credit_note && d.position.creditable_minor > 0 ? <div className="space-y-2 rounded-xl border p-3">
      <p className="font-semibold">{t('Issue credit note', 'Terbitkan credit note')}</p>
      <p className="text-xs text-[var(--egvox-text-muted)]">{d.notice}</p>
      <div className="grid gap-2 sm:grid-cols-[10rem_1fr]">
        <label className="text-xs">{t(`Amount (${cur})`, `Jumlah (${cur})`)}<input className={input} inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
        <label className="text-xs">{t('Reason (shown to the enterprise)', 'Alasan (ditampilkan ke enterprise)')}<input className={input} value={reason} onChange={(e) => setReason(e.target.value)} /></label></div>
      <button className={primaryBtn} disabled={busy || !creditMinor || creditMinor > d.position.creditable_minor || reason.trim().length < 10}
        onClick={() => run(async () => { await post(`/admin/finance/enterprise-invoices/${invoiceId}/credit-notes`, { amount_minor: creditMinor, reason: reason.trim() }, true); setAmount(''); setReason(''); },
          t('Credit note issued; the refund is in progress.', 'Credit note diterbitkan; refund sedang diproses.'))}>{t('Issue credit note', 'Terbitkan credit note')}</button></div> : null}
    {d.bank_settlements.length ? <ul className="space-y-1 text-xs">{d.bank_settlements.map((s) => <li key={s.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border p-2">
      <span>{t('Bank transfer', 'Transfer bank')} {s.bank_reference} · {s.value_date} · {m(s.amount_minor)}{s.decision_reason ? ' · ' + s.decision_reason : ''}</span><StatusPill value={s.status} /></li>)}</ul> : null}
    {d.invoice.status === 'issued' && d.permissions.settlement && !d.invoice.bank_settlement_pending && !d.bank_settlements.some((s) => s.status === 'recorded') ? <div className="space-y-2 rounded-xl border p-3">
      <p className="font-semibold">{t('Record offline bank transfer', 'Catat transfer bank offline')}</p>
      <p className="text-xs text-[var(--egvox-text-muted)]">{t(`The transfer must equal ${m(d.invoice.total_minor)}. A different finance operator approves it before the invoice is paid.`, `Transfer harus sama dengan ${m(d.invoice.total_minor)}. Operator finance lain menyetujuinya sebelum invoice lunas.`)}</p>
      <div className="grid gap-2 sm:grid-cols-2">
        <label className="text-xs">{t('Bank reference', 'Referensi bank')}<input className={input} value={bank.reference} onChange={(e) => setBank({ ...bank, reference: e.target.value })} /></label>
        <label className="text-xs">{t('Value date', 'Tanggal valuta')}<input type="date" className={input} value={bank.valueDate} onChange={(e) => setBank({ ...bank, valueDate: e.target.value })} /></label>
        <EvidenceInput value={bank.sha} onChange={(sha) => setBank({ ...bank, sha })} />
        <label className="text-xs">{t('Notes', 'Catatan')}<input className={input} value={bank.notes} onChange={(e) => setBank({ ...bank, notes: e.target.value })} /></label></div>
      <button className={primaryBtn} disabled={busy || bank.reference.trim().length < 4 || !bank.valueDate || !bank.sha}
        onClick={() => run(() => post(`/admin/finance/enterprise-invoices/${invoiceId}/bank-settlements`, { amount_minor: d.invoice.total_minor, bank_reference: bank.reference.trim(), value_date: bank.valueDate,
          evidence_sha256: bank.sha, notes: bank.notes.trim() }), t('Transfer recorded; awaiting second approval.', 'Transfer dicatat; menunggu persetujuan kedua.'))}>{t('Record transfer', 'Catat transfer')}</button></div> : null}
  </div>;
};

const ApprovalQueue: React.FC<{ refresh: number; onChanged: () => void }> = ({ refresh, onChanged }) => {
  const { t, locale } = useT();
  const [items, setItems] = useState<QueueItem[] | null>(null); const [error, setError] = useState(''); const [reason, setReason] = useState<Record<string, string>>({});
  const load = useCallback(async () => setItems((await egvoxApi<{ items: QueueItem[] }>('/admin/finance/bank-settlements?status=recorded')).items), []);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) { setError(errorText(e, t('Unable to load the approval queue', 'Tidak dapat memuat antrean persetujuan'))); setItems([]); } } })(); return () => { active = false; }; }, [load, refresh, t]);
  const decide = async (q: QueueItem, decision: 'approved' | 'rejected') => { setError(''); try { await post(`/admin/finance/bank-settlements/${q.id}/decision`, { decision, reason: reason[q.id] || '' }); await load(); onChanged(); }
    catch (e) { setError(errorText(e, t('The decision failed', 'Keputusan gagal'))); } };
  if (!items) return <LoadingBlock />;
  return <section className={card}><h3 className="font-bold">{t('Bank transfers awaiting approval', 'Transfer bank menunggu persetujuan')}</h3>
    {error ? <Notice error={error} /> : null}
    {!items.length ? <p className="mt-2 text-sm text-[var(--egvox-text-muted)]">{t('No bank transfers are waiting for approval.', 'Tidak ada transfer bank yang menunggu persetujuan.')}</p>
      : <ul className="mt-3 space-y-2 text-sm">{items.map((q) => <li key={q.id} className="rounded-xl border p-3">
        <p className="font-semibold">{q.invoice_number} · {q.organization_name} · {formatMinor(q.amount_minor, q.currency, locale)}</p>
        <p className="text-xs text-[var(--egvox-text-muted)]">{q.bank_reference} · {q.value_date} · <span className="font-mono">{q.evidence_sha256.slice(0, 16)}…</span></p>
        {q.recorded_by_me ? <p className="mt-2 text-xs">{t('You recorded this transfer; another finance operator must decide.', 'Anda mencatat transfer ini; operator finance lain harus memutuskan.')}</p>
          : <div className="mt-2 flex flex-wrap gap-2"><input className={input + ' max-w-xs'} placeholder={t('Decision note (required to reject)', 'Catatan keputusan (wajib untuk menolak)')} value={reason[q.id] || ''} onChange={(e) => setReason({ ...reason, [q.id]: e.target.value })} />
            <button className={primaryBtn} onClick={() => decide(q, 'approved')}>{t('Approve', 'Setujui')}</button>
            <button className={secondaryBtn} disabled={(reason[q.id] || '').trim().length < 5} onClick={() => decide(q, 'rejected')}>{t('Reject', 'Tolak')}</button></div>}
      </li>)}</ul>}</section>;
};

/** Super Admin / Finance module: enterprise invoices across organizations with credit notes and bank settlement. */
export const EnterpriseFinanceConsole: React.FC = () => {
  const { t, locale } = useT();
  const [status, setStatus] = useState<'' | 'issued' | 'paid'>('paid'); const [q, setQ] = useState('');
  const [data, setData] = useState<{ items: InvoiceRow[]; permissions: { credit_note: boolean; settlement: boolean } } | null>(null);
  const [error, setError] = useState(''); const [open, setOpen] = useState<string | null>(null); const [refresh, setRefresh] = useState(0);
  const load = useCallback(async () => { const params = new URLSearchParams(); if (status) params.set('status', status); if (q.trim()) params.set('q', q.trim());
    setData(await egvoxApi(`/admin/finance/enterprise-invoices?${params}`)); }, [status, q]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) { setError(errorText(e, t('Unable to load enterprise invoices', 'Tidak dapat memuat invoice enterprise'))); setData(null); } } })(); return () => { active = false; }; }, [load, refresh, t]);
  if (error && !data) return <section className={card}><h2 className="font-bold">{t('Enterprise invoices', 'Invoice enterprise')}</h2><Notice error={error} /></section>;
  if (!data) return <LoadingBlock />;
  return <div className="space-y-4">
    {data.permissions.settlement ? <ApprovalQueue refresh={refresh} onChanged={() => setRefresh((n) => n + 1)} /> : null}
    <section className={card}><div className="flex flex-wrap items-end justify-between gap-2"><div><h2 className="font-bold">{t('Enterprise invoices', 'Invoice enterprise')}</h2>
      <p className="text-xs text-[var(--egvox-text-muted)]">{t('Credit notes refund paid invoices with compensating ledger entries. Offline transfers need two finance operators.', 'Credit note mengembalikan dana invoice lunas dengan entri ledger kompensasi. Transfer offline memerlukan dua operator finance.')}</p></div>
      <div className="flex gap-2"><select className={input} value={status} onChange={(e) => setStatus(e.target.value as typeof status)}>
        <option value="paid">{t('Paid', 'Lunas')}</option><option value="issued">{t('Unpaid', 'Belum dibayar')}</option><option value="">{t('All', 'Semua')}</option></select>
        <input className={input} placeholder={t('Invoice, project or organization', 'Invoice, project, atau organisasi')} value={q} onChange={(e) => setQ(e.target.value)} /></div></div>
      {!data.items.length ? <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No enterprise invoices match.', 'Tidak ada invoice enterprise yang cocok.')}</p>
        : <ul className="mt-3 divide-y text-sm">{data.items.map((i) => <li key={i.id} className="py-3">
          <button className="flex w-full flex-wrap items-center justify-between gap-2 text-left" onClick={() => setOpen(open === i.id ? null : i.id)}>
            <span><b>{i.number}</b> · {i.project_code} · {i.organization_name}</span>
            <span className="flex items-center gap-2 tabular-nums">{formatMinor(i.total_minor, i.currency, locale)}
              {i.credited_minor ? <span className="text-xs text-[var(--egvox-text-muted)]">−{formatMinor(i.credited_minor, i.currency, locale)}</span> : null}
              {i.bank_settlement_pending ? <StatusPill value="pending_approval" /> : <StatusPill value={i.overdue ? 'overdue' : i.status} />}</span></button>
          {i.settlement_method ? <p className="text-xs text-[var(--egvox-text-muted)]">{i.settlement_method === 'provider' ? t('Paid through the payment provider', 'Dibayar melalui penyedia pembayaran') : t('Paid by bank transfer', 'Dibayar melalui transfer bank')}</p> : null}
          {open === i.id ? <InvoiceFinance invoiceId={i.id} onChanged={() => setRefresh((n) => n + 1)} /> : null}
        </li>)}</ul>}</section></div>;
};

type EnterpriseCreditNote = { id: string; number: string; invoice_number: string; currency: string; amount_minor: number; reason: string; refund_method: string; status: string; issued_at: string };
/** Enterprise workspace: credit notes issued against the organization's invoices (read-only). */
export const EnterpriseCreditNotes: React.FC<{ organizationId: string }> = ({ organizationId }) => {
  const { t, locale } = useT();
  const [items, setItems] = useState<EnterpriseCreditNote[] | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void egvoxApi<{ items: EnterpriseCreditNote[] }>(`/enterprise/organizations/${organizationId}/credit-notes`)
    .then((r) => { if (active) setItems(r.items); }).catch((e) => { if (active) { setError(errorText(e, t('Unable to load credit notes', 'Tidak dapat memuat credit note'))); setItems([]); } });
    return () => { active = false; }; }, [organizationId, t]);
  if (!items) return null;
  if (!items.length && !error) return null;
  return <section className={card}><h3 className="font-bold">{t('Credit notes', 'Credit note')}</h3>{error ? <Notice error={error} /> : null}
    <ul className="mt-2 divide-y text-sm">{items.map((c) => <li key={c.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
      <span><b>{c.number}</b> · {c.invoice_number} · {c.reason}</span>
      <span className="flex items-center gap-2 tabular-nums">{formatMinor(c.amount_minor, c.currency, locale)}<StatusPill value={c.status} /></span></li>)}</ul></section>;
};
