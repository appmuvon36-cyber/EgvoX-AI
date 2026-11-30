'use client';
// Super Admin: real (FastAPI-backed) home and commission policy module. Replaces the fixture dashboard (AGENTS.md §4).
import React, { useEffect, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { card, formatMinor, input, Notice, primaryBtn, toMinor } from '@/apps/web/workspace/recruitment-ui';
import { AdminPaymentsView } from '@/apps/web/workspace/PaymentsViews';

export const ADMIN_MODULE_PHASE: Record<string, string> = {
  verification: 'Use “Freelancer Moderation” and “Vendor Project Moderation” (KYB) for live queues · unified view: Phase 17',
  moderation: 'Use “Freelancer Moderation” and “Vendor Project Moderation” for live queues · unified view: Phase 17',
  projects: 'Phase 17 — Project oversight', orders: 'Phase 17 — Recruitment & Work Order oversight',
  annotation_oversight: 'Phase 12 — Annotation',
  enterprise: 'Phase 14 — Enterprise Partnership & CRM (inquiries: “Content & Inquiries”)', rights: 'Phase 17 — Rights & Compliance',
  disputes: 'Phase 11/17 — Disputes', analytics: 'Phase 17/24 — Reports & Analytics', audit: 'Phase 17 — Audit log viewer', config: 'Phase 17 — System configuration',
};

export const AdminHomeView: React.FC<{ locale: string; onNavigate: (module: string) => void }> = ({ locale, onNavigate }) => {
  const id = locale === 'id';
  const links: [string, string, string][] = [
    ['content', id ? 'Konten & Inquiry Enterprise' : 'Content & Enterprise Inquiries', 'Phase 03'],
    ['freelancer_network', id ? 'Moderasi Freelancer & Hak Portfolio' : 'Freelancer & Portfolio Rights Moderation', 'Phase 04'],
    ['vendor_projects', id ? 'KYB Vendor & Moderasi Project' : 'Vendor KYB & Project Moderation', 'Phase 05'],
    ['ops_monitor', id ? 'Spesifikasi Capture & Operasi Koleksi' : 'Capture Specification & Collection Operations', 'Phase 10'],
    ['media_qa', id ? 'Karantina Media Privat & Antrean QA' : 'Private Media Quarantine & QA Queue', 'Phase 09'],
    ['finance', id ? 'Kebijakan Fee, Pembayaran Regional & Ledger' : 'Fee Policy, Regional Payments & Ledger', 'Phase 07–08'],
  ];
  return <div className="space-y-5"><section className={card}><h1 className="text-xl font-bold">Super Admin Control Plane</h1>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Modul di bawah terhubung ke FastAPI dan data nyata. KPI platform agregat dibangun di Phase 17; tidak ada angka contoh yang ditampilkan.' : 'The modules below are connected to FastAPI and real data. Aggregate platform KPIs are built in Phase 17; no sample figures are shown.'}</p></section>
    <section className="grid gap-3 sm:grid-cols-2">{links.map(([m, label, phase]) => <button key={m} type="button" onClick={() => onNavigate(m)} className={card + ' text-left hover:bg-[var(--egvox-bg-subtle)]'}><p className="text-xs font-semibold text-[#027F86]">{phase}</p><p className="mt-1 font-bold">{label} →</p></button>)}</section></div>;
};

type Policy = { version: number; currency: string; region: string | null; fee_model: string; service_fee_bps: number; fee_payer: string; admin_fee_bps: number; admin_fee_fixed_minor: number;
  transaction_fee_bps: number; transaction_fee_fixed_minor: number; withholding_bps: number; description: string; created_at: string };
const EMPTY_FORM = { service: '', adminBps: '0', adminFixed: '0', txBps: '0', txFixed: '0', withholding: '0', description: '' };

export const CommissionPolicyAdminView: React.FC = () => {
  const [currency, setCurrency] = useState<'USD' | 'IDR'>('USD'); const [policy, setPolicy] = useState<Policy | null>(null); const [usable, setUsable] = useState(false);
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [form, setForm] = useState(EMPTY_FORM);
  const load = async (c: string) => { const r = await egvoxApi<{ policy: Policy | null; usable?: boolean }>('/commission-policies/current?currency=' + c); return r; };
  useEffect(() => { let active = true; void load(currency).then((r) => { if (active) { setPolicy(r.policy); setUsable(Boolean(r.usable)); } }).catch((e) => { if (active) setError(e instanceof Error ? e.message : 'Unable to load policy'); }); return () => { active = false; }; }, [currency]);
  const fixed = (v: string) => { const minor = toMinor(v || '0', currency); return minor === null ? NaN : minor; };
  const publish = async (e: React.FormEvent) => { e.preventDefault(); setError(''); setNotice('');
    const adminFixed = fixed(form.adminFixed); const txFixed = fixed(form.txFixed);
    if (Number.isNaN(adminFixed) || Number.isNaN(txFixed)) { setError('Fixed fees must be valid amounts (IDR in whole rupiah).'); return; }
    try {
      await egvoxApi('/admin/commission-policies', { method: 'POST', body: JSON.stringify({ currency, service_fee_bps: Number(form.service), admin_fee_bps: Number(form.adminBps), admin_fee_fixed_minor: adminFixed,
        transaction_fee_bps: Number(form.txBps), transaction_fee_fixed_minor: txFixed, withholding_bps: Number(form.withholding), description: form.description }) });
      setNotice('Policy version published. Existing offers keep their snapshot.'); setForm(EMPTY_FORM); const r = await load(currency); setPolicy(r.policy); setUsable(Boolean(r.usable));
    } catch (err) { setError(err instanceof Error ? err.message : 'Publish failed'); } };
  const pct = (bps: number) => (bps / 100).toLocaleString('en', { maximumFractionDigits: 2 }) + '%';
  return <div className="space-y-5"><section className={card}><h1 className="text-xl font-bold">Commission & Fee Disclosure Policy</h1>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">Fees are borne by the freelancer and deducted from the gross amount (ADR-0003): service fee, admin fee and transaction fee, plus statutory withholding. The recruiter pays the gross amount only. USD policies price International (Stripe) offers; IDR policies price Indonesia (Midtrans) offers. Versions are immutable; publishing requires recent MFA.</p>
    <label className="mt-3 block text-xs font-semibold">Currency / region<select value={currency} onChange={(e) => setCurrency(e.target.value as 'USD' | 'IDR')} className={input}><option value="USD">USD — International (Stripe)</option><option value="IDR">IDR — Indonesia (Midtrans)</option></select></label>
    <div className="mt-3 rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-sm">{policy ? <>v{policy.version}{!usable && <span className="ml-2 rounded bg-amber-100 px-1.5 text-xs text-amber-900">superseded model — publish a new version before offers can be prepared</span>}
      <ul className="mt-1 space-y-0.5 text-xs"><li>Service fee: {pct(policy.service_fee_bps)}</li><li>Admin fee: {pct(policy.admin_fee_bps)} + {formatMinor(policy.admin_fee_fixed_minor, policy.currency, 'en')}</li>
        <li>Transaction fee: {pct(policy.transaction_fee_bps)} + {formatMinor(policy.transaction_fee_fixed_minor, policy.currency, 'en')}</li><li>Withholding: {pct(policy.withholding_bps)}</li><li>Borne by: {policy.fee_payer}</li></ul>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{policy.description}</p></> : 'No policy configured — offers in this currency fail closed.'}</div></section>
    <Notice error={error} notice={notice} />
    <form onSubmit={publish} className={card + ' grid gap-3 md:grid-cols-2'}><h2 className="font-bold md:col-span-2">Publish new version ({currency})</h2>
      <label className="text-xs font-semibold">Service fee (basis points)<input required type="number" min={0} max={5000} value={form.service} onChange={(e) => setForm({ ...form, service: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Withholding (bps)<input required type="number" min={0} max={5000} value={form.withholding} onChange={(e) => setForm({ ...form, withholding: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Admin fee (bps)<input required type="number" min={0} max={2000} value={form.adminBps} onChange={(e) => setForm({ ...form, adminBps: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Admin fee fixed ({currency})<input required inputMode="decimal" value={form.adminFixed} onChange={(e) => setForm({ ...form, adminFixed: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Transaction fee (bps)<input required type="number" min={0} max={2000} value={form.txBps} onChange={(e) => setForm({ ...form, txBps: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Transaction fee fixed ({currency})<input required inputMode="decimal" value={form.txFixed} onChange={(e) => setForm({ ...form, txFixed: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold md:col-span-2">Approval reference / description<input required minLength={10} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} className={input} /></label>
      <div><button className={primaryBtn}>Publish policy version</button></div></form></div>;
};

export const FinanceAdminView: React.FC = () => <div className="space-y-8"><AdminPaymentsView /><CommissionPolicyAdminView /></div>;
