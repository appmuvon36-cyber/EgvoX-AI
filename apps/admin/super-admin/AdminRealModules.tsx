'use client';
// Super Admin: real (FastAPI-backed) home and commission policy module. Replaces the fixture dashboard (AGENTS.md §4).
import React, { useEffect, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { card, input, Notice, primaryBtn } from '@/apps/web/workspace/recruitment-ui';

export const ADMIN_MODULE_PHASE: Record<string, string> = {
  verification: 'Use “Freelancer Moderation” and “Vendor Project Moderation” (KYB) for live queues · unified view: Phase 17',
  moderation: 'Use “Freelancer Moderation” and “Vendor Project Moderation” for live queues · unified view: Phase 17',
  projects: 'Phase 17 — Project oversight', orders: 'Phase 17 — Recruitment & Work Order oversight',
  ops_monitor: 'Phase 09–13 — Data Operations pipeline', media_qa: 'Phase 09/11 — Private Media & Data QA', annotation_oversight: 'Phase 12 — Annotation',
  enterprise: 'Phase 14 — Enterprise Partnership & CRM (inquiries: “Content & Inquiries”)', rights: 'Phase 17 — Rights & Compliance',
  disputes: 'Phase 11/17 — Disputes', analytics: 'Phase 17/24 — Reports & Analytics', audit: 'Phase 17 — Audit log viewer', config: 'Phase 17 — System configuration',
};

export const AdminHomeView: React.FC<{ locale: string; onNavigate: (module: string) => void }> = ({ locale, onNavigate }) => {
  const id = locale === 'id';
  const links: [string, string, string][] = [
    ['content', id ? 'Konten & Inquiry Enterprise' : 'Content & Enterprise Inquiries', 'Phase 03'],
    ['freelancer_network', id ? 'Moderasi Freelancer & Hak Portfolio' : 'Freelancer & Portfolio Rights Moderation', 'Phase 04'],
    ['vendor_projects', id ? 'KYB Vendor & Moderasi Project' : 'Vendor KYB & Project Moderation', 'Phase 05'],
    ['finance', id ? 'Kebijakan Komisi & Fee Disclosure' : 'Commission & Fee Disclosure Policy', 'Phase 07'],
  ];
  return <div className="space-y-5"><section className={card}><h1 className="text-xl font-bold">Super Admin Control Plane</h1>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Modul di bawah terhubung ke FastAPI dan data nyata. KPI platform agregat dibangun di Phase 17; tidak ada angka contoh yang ditampilkan.' : 'The modules below are connected to FastAPI and real data. Aggregate platform KPIs are built in Phase 17; no sample figures are shown.'}</p></section>
    <section className="grid gap-3 sm:grid-cols-2">{links.map(([m, label, phase]) => <button key={m} type="button" onClick={() => onNavigate(m)} className={card + ' text-left hover:bg-[var(--egvox-bg-subtle)]'}><p className="text-xs font-semibold text-[#027F86]">{phase}</p><p className="mt-1 font-bold">{label} →</p></button>)}</section></div>;
};

type Policy = { version: number; currency: string; platform_fee_bps: number; platform_fee_payer: string; processing_fee_bps: number; withholding_bps: number; description: string; created_at: string };
export const CommissionPolicyAdminView: React.FC = () => {
  const [currency, setCurrency] = useState('IDR'); const [policy, setPolicy] = useState<Policy | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [form, setForm] = useState({ platform: '', payer: 'recruiter', processing: '', withholding: '', description: '' });
  useEffect(() => { let active = true; void egvoxApi<{ policy: Policy | null }>('/commission-policies/current?currency=' + currency).then((r) => { if (active) setPolicy(r.policy); }).catch((e) => { if (active) setError(e instanceof Error ? e.message : 'Unable to load policy'); }); return () => { active = false; }; }, [currency]);
  const publish = async (e: React.FormEvent) => { e.preventDefault(); setError(''); setNotice(''); try {
    await egvoxApi('/admin/commission-policies', { method: 'POST', body: JSON.stringify({ currency, platform_fee_bps: Number(form.platform), platform_fee_payer: form.payer, processing_fee_bps: Number(form.processing), withholding_bps: Number(form.withholding), description: form.description }) });
    setNotice('Policy version published. Existing offers keep their snapshot.'); setPolicy((await egvoxApi<{ policy: Policy | null }>('/commission-policies/current?currency=' + currency)).policy);
  } catch (err) { setError(err instanceof Error ? err.message : 'Publish failed'); } };
  return <div className="space-y-5"><section className={card}><h1 className="text-xl font-bold">Commission & Fee Disclosure Policy</h1>
    <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">Rates are a business decision (Master PRD §32). Offers cannot be prepared for a currency until a policy version exists. Versions are immutable; publishing requires recent MFA.</p>
    <label className="mt-3 block text-xs font-semibold">Currency<select value={currency} onChange={(e) => setCurrency(e.target.value)} className={input}><option>IDR</option><option>USD</option></select></label>
    <div className="mt-3 rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-sm">{policy ? <>v{policy.version}: platform {policy.platform_fee_bps / 100}% (paid by {policy.platform_fee_payer}) · processing {policy.processing_fee_bps / 100}% · withholding {policy.withholding_bps / 100}%<p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{policy.description}</p></> : 'No policy configured — offers in this currency fail closed.'}</div></section>
    <Notice error={error} notice={notice} />
    <form onSubmit={publish} className={card + ' grid gap-3 md:grid-cols-2'}><h2 className="font-bold md:col-span-2">Publish new version</h2>
      <label className="text-xs font-semibold">Platform fee (basis points)<input required type="number" min={0} max={5000} value={form.platform} onChange={(e) => setForm({ ...form, platform: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Platform fee payer<select value={form.payer} onChange={(e) => setForm({ ...form, payer: e.target.value })} className={input}><option value="recruiter">recruiter</option><option value="freelancer">freelancer</option></select></label>
      <label className="text-xs font-semibold">Processing fee (bps)<input required type="number" min={0} max={2000} value={form.processing} onChange={(e) => setForm({ ...form, processing: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold">Withholding (bps)<input required type="number" min={0} max={5000} value={form.withholding} onChange={(e) => setForm({ ...form, withholding: e.target.value })} className={input} /></label>
      <label className="text-xs font-semibold md:col-span-2">Approval reference / description<input required minLength={10} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} className={input} /></label>
      <div><button className={primaryBtn}>Publish policy version</button></div></form></div>;
};
