'use client';
// Phase 08 — regional payments (ADR-0003). International: Stripe/USD. Indonesia: Midtrans/IDR. The payment region is
// bound server-side to the organization; the URL locale (/ = English, /id = Bahasa Indonesia) only changes language.
import React, { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill, toMinor } from './recruitment-ui';
import { statusLabel } from '@/packages/i18n/status-labels';

type Org = { id: string; kind: 'vendor' | 'enterprise'; legal_name: string };
type Profile = { region: 'international' | 'indonesia'; provider: 'stripe' | 'midtrans'; currency: 'USD' | 'IDR'; provider_configured: boolean; provisional?: boolean; notice: string };
type Balance = { available_minor: number; reserved_minor: number; committed_minor: number; refund_pending_minor: number; pending_topups_minor: number; currency: string; pending_note: string };
type Topup = { id: string; provider_order_id: string; currency: string; amount_minor: number; status: string; failure_reason: string | null; created_at: string; settled_at: string | null };
type Invoice = { id: string; number: string; currency: string; total_minor: number; issued_at: string };
type Refund = { id: string; currency: string; amount_minor: number; status: string; reason: string; created_at: string };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const PROVIDER_LABEL = { stripe: 'Stripe', midtrans: 'Midtrans' } as const;

export const VendorBillingView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [org, setOrg] = useState<Org | null>(null); const [profile, setProfile] = useState<Profile | null>(null);
  const [balance, setBalance] = useState<Balance | null>(null); const [topups, setTopups] = useState<Topup[]>([]); const [invoices, setInvoices] = useState<Invoice[]>([]); const [refunds, setRefunds] = useState<Refund[]>([]);
  const [amount, setAmount] = useState(''); const [refundFor, setRefundFor] = useState(''); const [refundAmount, setRefundAmount] = useState(''); const [refundReason, setRefundReason] = useState('');
  const [loading, setLoading] = useState(true); const [busy, setBusy] = useState(false); const [error, setError] = useState(''); const [notice, setNotice] = useState('');

  const fetchAll = useCallback(async (orgId: string) => {
    const p = await egvoxApi<Profile>('/payments/billing-profile?organization_id=' + orgId);
    const base = '/payments/' + p.region;
    const [b, t, i, r] = await Promise.all([
      egvoxApi<Balance>(base + '/balance?organization_id=' + orgId), egvoxApi<{ items: Topup[] }>(base + '/topups?organization_id=' + orgId),
      egvoxApi<{ items: Invoice[] }>(base + '/invoices?organization_id=' + orgId), egvoxApi<{ items: Refund[] }>(base + '/refunds?organization_id=' + orgId)]);
    return { p, b: b as Balance | null, t: t.items || [], i: i.items || [], r: r.items || [] };
  }, []);
  const apply = useCallback((d: Awaited<ReturnType<typeof fetchAll>>) => { setProfile(d.p); setBalance(d.b); setTopups(d.t); setInvoices(d.i); setRefunds(d.r); }, []);

  useEffect(() => { let active = true; void (async () => {
    try {
      const orgs = await egvoxApi<{ items: Org[] }>('/organizations'); const vendor = (orgs.items || []).find((o) => o.kind === 'vendor') || null;
      if (!vendor) { if (active) setOrg(null); return; }
      await egvoxApi('/organizations/' + vendor.id + '/context', { method: 'POST', body: '{}' });
      const d = await fetchAll(vendor.id); if (!active) return; setOrg(vendor); apply(d);
      const params = new URLSearchParams(window.location.search);
      if (params.get('topup') && params.get('result') === 'returned') setNotice(id ? 'Pembayaran sedang dikonfirmasi oleh provider. Saldo bertambah setelah notifikasi settlement terverifikasi diterima.' : 'Your payment is being confirmed by the provider. The balance updates only after a verified settlement notification is received.');
      if (params.get('result') === 'canceled') setNotice(id ? 'Pembayaran dibatalkan. Tidak ada dana yang ditambahkan.' : 'Payment was canceled. No funds were added.');
    } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat penagihan':'Unable to load billing'))); } finally { if (active) setLoading(false); } })(); return () => { active = false; }; }, [fetchAll, apply, id]);

  const reload = async () => { if (org) apply(await fetchAll(org.id)); };
  const topup = async (e: React.FormEvent) => {
    e.preventDefault(); if (!org || !profile) return; setError(''); setNotice('');
    const minor = toMinor(amount, profile.currency);
    if (minor === null) { setError(id ? 'Jumlah tidak valid.' : 'Invalid amount.'); return; }
    setBusy(true);
    try {
      const r = await egvoxApi<{ checkout_url: string | null }>('/payments/' + profile.region + '/topups?organization_id=' + org.id, { method: 'POST', body: JSON.stringify({ amount_minor: minor }), headers: { 'Idempotency-Key': idempotencyKey() } });
      if (r.checkout_url) window.location.assign(r.checkout_url); else await reload();
    } catch (err) { setError(errorText(err, 'Top-up failed')); } finally { setBusy(false); }
  };
  const refund = async (e: React.FormEvent) => {
    e.preventDefault(); if (!org || !profile) return; setError('');
    const minor = toMinor(refundAmount, profile.currency); if (minor === null) { setError(id ? 'Jumlah tidak valid.' : 'Invalid amount.'); return; }
    try { await egvoxApi('/payments/' + profile.region + '/refunds?organization_id=' + org.id, { method: 'POST', body: JSON.stringify({ payment_order_id: refundFor, amount_minor: minor, reason: refundReason }), headers: { 'Idempotency-Key': idempotencyKey() } });
      setRefundFor(''); setRefundAmount(''); setRefundReason(''); setNotice(id ? 'Refund diajukan ke provider.' : 'Refund submitted to the provider.'); await reload();
    } catch (err) { setError(errorText(err, (id?'Refund gagal':'Refund failed'))); }
  };

  if (loading) return <main className="mx-auto max-w-5xl p-6"><LoadingBlock /></main>;
  if (!org) return <main className="mx-auto max-w-5xl p-6"><Notice error={error} /><p className="mt-4 text-sm">{id ? 'Billing hanya untuk organisasi Vendor.' : 'Billing is available to Vendor organizations only.'}</p></main>;
  const cur = profile?.currency || 'USD';
  return <main className="mx-auto max-w-6xl space-y-5 px-4 py-6 sm:px-6">
    <header><p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">EgvoX · {profile?.region === 'indonesia' ? 'Indonesia · Midtrans · IDR' : 'International · Stripe · USD'}</p>
      <h1 className="mt-1 text-2xl font-bold">{id ? 'Saldo Rekrutmen & Billing' : 'Recruitment Balance & Billing'}</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{org.legal_name}</p></header>
    <Notice error={error} notice={notice} />
    {profile && <section className={card}><p className="text-sm">{id ? 'Wilayah pembayaran organisasi ini' : 'This organization pays in the'} <strong>{profile.region === 'indonesia' ? 'Indonesia' : 'International'}</strong> {id ? 'melalui' : 'region via'} <strong>{PROVIDER_LABEL[profile.provider]}</strong> ({profile.currency}). {id ? 'Wilayah ditentukan oleh negara legal organisasi dan tidak berubah setelah transaksi pertama.' : 'The region follows the organization’s legal country and is fixed after the first payment.'}</p>
      {profile.region === 'indonesia' && locale !== 'id' && <Link href="/id/billing" className="mt-2 inline-block text-xs font-semibold text-[#027F86]">Buka dalam Bahasa Indonesia →</Link>}
      {profile.region === 'international' && locale === 'id' && <Link href="/billing" className="mt-2 inline-block text-xs font-semibold text-[#027F86]">Open in English →</Link>}
      {!profile.provider_configured && <p className="mt-3 rounded-lg bg-amber-50 p-2 text-xs text-amber-900">{PROVIDER_LABEL[profile.provider]} {id ? 'belum dikonfigurasi untuk wilayah ini. Top-up dinonaktifkan; tidak ada pembayaran yang disimulasikan.' : 'is not configured for this region yet. Top-ups are disabled; no payment is simulated.'}</p>}
      <p className="mt-3 text-[11px] text-[var(--egvox-text-muted)]">{profile.notice}</p></section>}
    {balance && <section className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">{[[id ? 'Tersedia (settled)' : 'Available (settled)', balance.available_minor], [id ? 'Direservasi untuk penawaran' : 'Reserved for offers', balance.reserved_minor], [id ? 'Terikat ke Work Order' : 'Committed to Work Orders', balance.committed_minor], [id ? 'Top-up menunggu (belum dana)' : 'Pending top-ups (not funds)', balance.pending_topups_minor]].map(([label, v]) => <div key={String(label)} className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4"><p className="text-xs text-[var(--egvox-text-muted)]">{label}</p><p className="mt-2 text-xl font-bold tabular-nums">{formatMinor(Number(v), cur, locale)}</p></div>)}</section>}
    {profile && <form onSubmit={topup} className={card + ' grid gap-3 sm:grid-cols-[1fr_auto] sm:items-end'}><label className="text-xs font-semibold">{id ? 'Jumlah top-up' : 'Top-up amount'} ({cur}){profile.currency === 'IDR' ? (id ? ' — rupiah utuh, min. Rp 50.000' : ' — whole rupiah, min. Rp 50,000') : (id ? ' — min. $10' : ' — min. $10.00')}<input required inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} className={input} /></label>
      <button disabled={busy || !profile.provider_configured} className={primaryBtn}>{busy ? '…' : (id ? 'Bayar via ' : 'Pay with ') + PROVIDER_LABEL[profile.provider]}</button>
      <p className="text-[11px] text-[var(--egvox-text-muted)] sm:col-span-2">{id ? 'Anda diarahkan ke halaman pembayaran resmi provider. EgvoX tidak menyimpan data kartu atau rekening.' : 'You are redirected to the provider’s hosted payment page. EgvoX never stores card or bank credentials.'}</p></form>}
    <section className={card}><h2 className="font-bold">{id ? 'Riwayat top-up' : 'Top-up history'}</h2><div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{topups.map((t) => <div key={t.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm"><span><span className="font-mono text-xs">{t.provider_order_id}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{new Date(t.created_at).toLocaleString()}{t.failure_reason ? ' · ' + t.failure_reason : ''}</span></span><span className="flex items-center gap-2"><span className="tabular-nums">{formatMinor(t.amount_minor, t.currency, locale)}</span><StatusPill value={t.status} />{['settled', 'partially_refunded'].includes(t.status) && <button type="button" className={secondaryBtn} onClick={() => setRefundFor(t.id)}>{id ? 'Refund' : 'Refund'}</button>}</span></div>)}</div>{!topups.length && <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada top-up.' : 'No top-ups yet.'}</p>}</section>
    {refundFor && <form onSubmit={refund} className={card + ' grid gap-3 sm:grid-cols-2'}><h2 className="font-bold sm:col-span-2">{id ? 'Ajukan refund saldo tersedia' : 'Request a refund of available balance'}</h2><label className="text-xs font-semibold">{id ? 'Jumlah' : 'Amount'} ({cur})<input required value={refundAmount} onChange={(e) => setRefundAmount(e.target.value)} className={input} /></label><label className="text-xs font-semibold">{id ? 'Alasan' : 'Reason'}<input required minLength={3} value={refundReason} onChange={(e) => setRefundReason(e.target.value)} className={input} /></label><div className="flex gap-2"><button className={primaryBtn}>{id ? 'Ajukan refund' : 'Request refund'}</button><button type="button" className={secondaryBtn} onClick={() => setRefundFor('')}>{id ? 'Batal' : 'Cancel'}</button></div></form>}
    <section className={card}><h2 className="font-bold">{id ? 'Refund' : 'Refunds'}</h2><div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{refunds.map((r) => <div key={r.id} className="flex flex-wrap justify-between gap-2 py-2 text-sm"><span>{r.reason}</span><span className="flex items-center gap-2"><span className="tabular-nums">{formatMinor(r.amount_minor, r.currency, locale)}</span><StatusPill value={r.status} /></span></div>)}</div>{!refunds.length && <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada refund.' : 'No refunds.'}</p>}</section>
    <section className={card}><h2 className="font-bold">{id ? 'Faktur / kuitansi' : 'Invoices / receipts'}</h2><div className="mt-2 divide-y divide-[var(--egvox-border-default)]">{invoices.map((i) => <div key={i.id} className="flex justify-between gap-2 py-2 text-sm"><span className="font-mono text-xs">{i.number}</span><span className="tabular-nums">{formatMinor(i.total_minor, i.currency, locale)} · {new Date(i.issued_at).toLocaleDateString()}</span></div>)}</div>{!invoices.length && <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Faktur terbit setelah settlement terverifikasi.' : 'Invoices are issued after verified settlement.'}</p>}</section>
  </main>;
};

type PayoutAccount = { id: string; status: string; display_hint: string };
type Eligibility = { payable_minor: number; payout_pending_minor: number; currency: string; reason: string | null };
export const FreelancerEarningsView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [region, setRegion] = useState<'international' | 'indonesia'>(id ? 'indonesia' : 'international');
  const [accounts, setAccounts] = useState<PayoutAccount[]>([]); const [configured, setConfigured] = useState(false); const [elig, setElig] = useState<Eligibility | null>(null);
  const [bank, setBank] = useState({ account_name: '', bank_code: '', account_number: '' }); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [loading, setLoading] = useState(true);
  const fetchRegion = useCallback(async (r: string) => {
    const [a, e] = await Promise.all([egvoxApi<{ items: PayoutAccount[]; provider_configured: boolean }>('/payments/' + r + '/payout-accounts'), egvoxApi<Eligibility>('/payments/' + r + '/payouts/eligibility')]);
    return { a, e };
  }, []);
  useEffect(() => { let active = true; void fetchRegion(region).then(({ a, e }) => { if (active) { setAccounts(a.items || []); setConfigured(a.provider_configured); setElig(e); setError(''); } })
    .catch((err) => { if (active) setError(errorText(err, (id?'Tidak dapat memuat pendapatan':'Unable to load earnings'))); }).finally(() => { if (active) setLoading(false); }); return () => { active = false; }; }, [id, region, fetchRegion]);
  const onboard = async () => { try { const r = await egvoxApi<{ onboarding_url: string }>('/payments/international/payout-accounts/onboarding', { method: 'POST', body: '{}' }); window.location.assign(r.onboarding_url); } catch (e) { setError(errorText(e, (id?'Onboarding gagal':'Onboarding failed'))); } };
  const saveBank = async (ev: React.FormEvent) => { ev.preventDefault(); setError(''); try { await egvoxApi('/payments/indonesia/payout-accounts/beneficiary', { method: 'POST', body: JSON.stringify(bank) }); setNotice('Rekening payout tersimpan di Midtrans Iris.'); const d = await fetchRegion(region); setAccounts(d.a.items || []); } catch (e) { setError(errorText(e, (id?'Tidak dapat menyimpan rekening payout':'Unable to save payout account'))); } };
  return <main className="mx-auto max-w-5xl space-y-5 px-4 py-8 sm:px-6">
    <header><h1 className="text-2xl font-bold">{id ? 'Pendapatan & Payout' : 'Earnings & Payouts'}</h1><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Biaya layanan, biaya admin dan biaya transaksi ditanggung freelancer dan dipotong dari nilai bruto sesuai rincian di setiap penawaran.' : 'Service, admin and transaction fees are borne by the freelancer and deducted from the gross amount, as itemized in every offer.'}</p></header>
    <div className="flex gap-2">{(['international', 'indonesia'] as const).map((r) => <button key={r} type="button" onClick={() => { if (r !== region) { setLoading(true); setRegion(r); } }} className={region === r ? primaryBtn : secondaryBtn}>{r === 'international' ? 'International · Stripe · USD' : 'Indonesia · Midtrans · IDR'}</button>)}</div>
    <Notice error={error} notice={notice} />
    {loading ? <LoadingBlock /> : <>
      <section className={card}><h2 className="font-bold">{id ? 'Dapat dicairkan' : 'Payable'}</h2><p className="mt-2 text-2xl font-bold tabular-nums">{formatMinor(elig?.payable_minor ?? 0, elig?.currency || (region === 'indonesia' ? 'IDR' : 'USD'), locale)}</p>{elig?.reason && <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Kelayakan payout berasal dari unit yang diterima QA dan dirilis ke saldo payable Anda. Belum ada pekerjaan diterima yang dapat dibayarkan.' : elig.reason}</p>}</section>
      <section className={card}><h2 className="font-bold">{id ? 'Akun payout' : 'Payout account'}</h2>
        {accounts.map((a) => <p key={a.id} className="mt-2 text-sm">{a.display_hint} · <StatusPill value={a.status} /></p>)}
        {!configured && <p className="mt-2 text-xs text-amber-900">{region === 'international' ? 'Stripe' : 'Midtrans Iris'} {id ? 'belum dikonfigurasi; pendaftaran payout belum tersedia.' : 'is not configured yet; payout setup is unavailable.'}</p>}
        {region === 'international' && configured && <button type="button" onClick={() => void onboard()} className={primaryBtn + ' mt-3'}>{accounts.length ? 'Continue Stripe onboarding' : 'Set up Stripe payouts'}</button>}
        {region === 'indonesia' && configured && <form onSubmit={saveBank} className="mt-3 grid gap-3 sm:grid-cols-3"><label className="text-xs font-semibold">Nama pemilik rekening<input required value={bank.account_name} onChange={(e) => setBank({ ...bank, account_name: e.target.value })} className={input} /></label><label className="text-xs font-semibold">Kode bank (mis. bca, mandiri)<input required pattern="[a-z0-9_]{2,30}" value={bank.bank_code} onChange={(e) => setBank({ ...bank, bank_code: e.target.value.toLowerCase() })} className={input} /></label><label className="text-xs font-semibold">Nomor rekening<input required pattern="[0-9]{6,20}" value={bank.account_number} onChange={(e) => setBank({ ...bank, account_number: e.target.value })} className={input} /></label><div><button className={primaryBtn}>Simpan rekening</button></div><p className="text-[11px] text-[var(--egvox-text-muted)] sm:col-span-3">Detail rekening disimpan di Midtrans Iris; EgvoX hanya menyimpan petunjuk yang disamarkan.</p></form>}
      </section></>}
  </main>;
};

type Overview = { region: string; currency: string; provider_configured: boolean; orders: { status: string; n: number; total: number }[]; ledger: { account_type: string; total: number }[]; events: { event_type: string; processing_result: string; received_at: string }[] };
type Recon = { id: string; issues: Record<string, unknown>[]; settled_minor: number; provider_clearing_minor: number };
export const AdminPaymentsView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [region, setRegion] = useState<'international' | 'indonesia'>('international');
  const [data, setData] = useState<Overview | null>(null); const [recon, setRecon] = useState<Recon | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void egvoxApi<Overview>('/admin/payments/overview?region=' + region).then((r) => { if (active) { setData(r); setError(''); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat pembayaran':'Unable to load payments'))); }); return () => { active = false; }; }, [id, region]);
  const run = async () => { setError(''); try { setRecon(await egvoxApi<Recon>('/admin/payments/reconciliation?region=' + region, { method: 'POST', body: '{}' })); } catch (e) { setError(errorText(e, (id?'Rekonsiliasi gagal':'Reconciliation failed'))); } };
  return <div className="space-y-5"><section className={card}><h1 className="text-xl font-bold">{id?'Pembayaran regional & ledger':'Regional payments & ledger'}</h1><div className="mt-3 flex gap-2">{(['international', 'indonesia'] as const).map((r) => <button key={r} type="button" onClick={() => { if (r !== region) { setData(null); setRecon(null); setRegion(r); } }} className={region === r ? primaryBtn : secondaryBtn}>{r === 'international' ? 'International · Stripe · USD' : 'Indonesia · Midtrans · IDR'}</button>)}</div></section>
    <Notice error={error} />
    {!data ? <LoadingBlock /> : <>
      <section className={card}><p className="text-sm">{id ? 'Penyedia terkonfigurasi' : 'Provider configured'}: <strong>{data.provider_configured ? (id ? 'ya' : 'yes') : (id ? 'tidak' : 'no')}</strong></p><h2 className="mt-3 font-bold">{id?'Top-up per status':'Top-ups by status'}</h2>{data.orders.map((o) => <p key={o.status} className="text-sm">{statusLabel(o.status, locale)}: {o.n} · {formatMinor(Number(o.total), data.currency, locale)}</p>)}{!data.orders.length && <p className="text-sm text-[var(--egvox-text-muted)]">{id?'Belum ada order pembayaran.':'No payment orders.'}</p>}
        <h2 className="mt-3 font-bold">{id?'Saldo ledger':'Ledger balances'}</h2>{data.ledger.map((l) => <p key={l.account_type} className="text-sm">{l.account_type}: {formatMinor(Number(l.total), data.currency, 'en')}</p>)}{!data.ledger.length && <p className="text-sm text-[var(--egvox-text-muted)]">{id?'Belum ada aktivitas ledger.':'No ledger activity.'}</p>}</section>
      <section className={card}><div className="flex items-center justify-between"><h2 className="font-bold">{id?'Rekonsiliasi':'Reconciliation'}</h2><button type="button" onClick={() => void run()} className={primaryBtn}>{id?'Jalankan rekonsiliasi':'Run reconciliation'}</button></div>
        {recon && <div className="mt-2 text-sm"><p>{recon.issues.length ? `${recon.issues.length} ${id ? 'masalah' : 'issue(s)'}` : (id ? 'Tidak ada ketidaksesuaian.' : 'No mismatches found.')}</p><pre className="mt-2 max-h-60 overflow-auto rounded-lg bg-[var(--egvox-bg-canvas)] p-2 text-xs">{JSON.stringify(recon, null, 2)}</pre></div>}</section>
      <section className={card}><h2 className="font-bold">{id?'Event penyedia terverifikasi terbaru':'Recent verified provider events'}</h2>{data.events.map((ev, i) => <p key={i} className="text-xs">{new Date(ev.received_at).toLocaleString()} · {ev.event_type} · {ev.processing_result}</p>)}{!data.events.length && <p className="text-sm text-[var(--egvox-text-muted)]">{id?'Belum ada event diterima.':'No events received.'}</p>}</section></>}
  </div>;
};
