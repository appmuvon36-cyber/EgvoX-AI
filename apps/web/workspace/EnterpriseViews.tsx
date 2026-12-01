'use client';
// Phase 14 — Enterprise Partnership & CRM (Master PRD §11.1–11.2). Every value comes from FastAPI: enterprise requests,
// the lead lifecycle, immutable requirement versions, versioned proposals in integer minor units and contracts with SLA,
// commercial and procurement/PO terms. Discovery notes are internal to EgvoX; there is no chat (AGENTS.md §2). Enterprises
// never recruit marketplace freelancers directly — delivery runs through EgvoX Official Projects (Phases 15–16).
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { card, formatMinor, idempotencyKey, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, statusLabel, StatusPill, toMinor } from './recruitment-ui';

type Org = { id: string; kind: string; legal_name: string; verification_status?: string };
type RequestRow = { id: string; code: string; status: string; company_legal_name: string; use_case: string; estimated_quantity: number | null; quantity_unit: string;
  deadline: string | null; created_at: string; updated_at: string; proposal_status?: string | null; contract_status?: string | null; owner_name?: string | null;
  country_code?: string; source?: string; budget_currency?: string | null; budget_min_minor?: number | null; budget_max_minor?: number | null };
type Requirement = { id: string; version: number; specification: Record<string, unknown>; specification_sha256: string; change_note: string; confirmed_at: string | null; created_at: string };
type Line = { description: string; unit: string; quantity_milli: number; unit_price_minor: number; amount_minor: number };
type Proposal = { id: string; version: number; status: string; title: string; scope: string; deliverables: string[]; currency: string; line_items: Line[];
  subtotal_minor: number; tax_minor: number; total_minor: number; payment_schedule: { title: string; due?: string; amount_minor: number }[];
  sla_terms: Record<string, unknown>; commercial_terms: Record<string, unknown>; valid_until: string; decision_reason: string | null; requirement_version_id: string };
type Contract = { id: string; contract_number: string; status: string; currency: string; total_minor: number; terms: Record<string, unknown>; effective_date: string | null;
  end_date: string | null; po_required: boolean; po_number: string | null; po_amount_minor: number | null; billing_entity: string; billing_address: string; tax_id: string;
  procurement_contact_name: string; procurement_contact_email: string; supplier_registration_ref: string; payment_terms_days: number; terms_sha256: string | null;
  platform_signed_at: string | null; platform_signer_name: string | null; enterprise_signed_at: string | null; enterprise_signer_name: string | null };
type Detail = RequestRow & { organization_id: string | null; organization_name: string | null; business_email: string; contact_person: string; contact_role: string;
  activity_categories: string[]; target_locations: string[]; delivery_format: string; security_requirements: string; procurement_requirements: string;
  legal_compliance_needs: string; capture_requirements: Record<string, unknown>; annotation_requirements: Record<string, unknown>; status_reason: string | null;
  requirements: Requirement[]; proposals: Proposal[]; contract: Contract | null;
  notes: { id: string; topic: string; body: string; source: string; created_at: string; author: string | null }[];
  events: { action: string; from_status: string | null; to_status: string | null; created_at: string }[];
  viewer: { crm: boolean; approver: boolean; decide: boolean; sign: boolean } };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const post = <T,>(path: string, body: unknown, idem = false) => egvoxApi<T>(path, { method: 'POST', body: JSON.stringify(body), headers: idem ? { 'Idempotency-Key': idempotencyKey() } : undefined });
const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const pretty = (o: unknown) => JSON.stringify(o, null, 2);
const STAGES = ['lead_submitted', 'qualification', 'discovery', 'requirements_defined', 'proposal_draft', 'proposal_sent', 'negotiation', 'contract_pending', 'contract_signed'];

export async function activeEnterpriseOrg(): Promise<Org | null> {
  const orgs = await egvoxApi<{ items: Org[] }>('/organizations');
  const ent = (orgs.items || []).find((o) => o.kind === 'enterprise') || null;
  if (ent) await egvoxApi('/organizations/' + ent.id + '/context', { method: 'POST', body: '{}' });
  return ent;
}

const UNIT_ID: Record<string, string> = { video_hours: 'jam video', clips: 'klip', sessions: 'sesi', tasks: 'tugas', frames: 'frame' };
const Stepper: React.FC<{ status: string }> = ({ status }) => {
  const { locale } = useAppState(); const idx = STAGES.indexOf(status);
  return <ol className="mt-3 flex flex-wrap gap-1 text-[10px]">{STAGES.map((s, i) => <li key={s} className={'rounded-full border px-2 py-0.5 ' + (i < idx ? 'border-[#027F86]/40 text-[#027F86]' : i === idx ? 'border-[#027F86] bg-[#027F86] text-white' : 'border-[var(--egvox-border-default)] text-[var(--egvox-text-muted)]')}>{statusLabel(s, locale)}</li>)}
    {['disqualified', 'withdrawn'].includes(status) && <li><StatusPill value={status} /></li>}</ol>;
};

// ------------------------------------------------------------------------------------------- shared detail
const RequestDetail: React.FC<{ requestId: string; onChanged: () => void }> = ({ requestId, onChanged }) => {
  const { t, locale } = useT();
  const [d, setD] = useState<Detail | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [note, setNote] = useState({ topic: 'use_case', body: '', source: 'meeting' }); const [spec, setSpec] = useState(''); const [specNote, setSpecNote] = useState('');
  const [declineReason, setDeclineReason] = useState(''); const [proc, setProc] = useState<Record<string, string>>({}); const [sign, setSign] = useState({ name: '', title: '' });
  const [po, setPo] = useState({ number: '', amount: '' }); const [statusReason, setStatusReason] = useState(''); const [linkOrg, setLinkOrg] = useState('');
  const [prop, setProp] = useState({ title: '', scope: '', deliverables: '', currency: 'USD', lines: [{ description: '', unit: 'video hour', quantity: '', price: '' }], tax: '0',
    schedule: [{ title: '', amount: '' }], sla: '{\n  "response_hours": 24\n}', commercial: '{\n  "payment_terms_days": 30\n}', valid: '' });
  const [contract, setContract] = useState({ effective: '', end: '', po_required: false, days: 30, clauses: '', law: '' });
  const load = useCallback(async () => { const r = await egvoxApi<Detail>('/crm/requests/' + requestId); setD(r);
    if (r.contract) setProc({ billing_entity: r.contract.billing_entity, billing_address: r.contract.billing_address, tax_id: r.contract.tax_id, procurement_contact_name: r.contract.procurement_contact_name,
      procurement_contact_email: r.contract.procurement_contact_email, supplier_registration_ref: r.contract.supplier_registration_ref });
    if (!spec && r.requirements[0]) setSpec(pretty(r.requirements[0].specification)); }, [requestId, spec]);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load request', 'Tidak dapat memuat permintaan'))); } })(); return () => { active = false; }; }, [load, t]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice(''); try { await fn(); setNotice(ok); await load(); onChanged(); } catch (e) { setError(errorText(e, t('Action failed', 'Aksi gagal'))); } finally { setBusy(false); } };
  if (!d) return <div className="mt-3"><Notice error={error} /><LoadingBlock /></div>;
  const v = d.viewer; const latestReq = d.requirements[0]; const sent = d.proposals.find((p) => p.status === 'sent'); const c = d.contract;
  const money = (m: number | null | undefined, cur: string) => formatMinor(m ?? 0, cur, locale);
  const buildProposal = () => {
    const cur = prop.currency; const lines = prop.lines.map((l) => ({ description: l.description, unit: l.unit, quantity: Number(l.quantity), unit_price_minor: toMinor(l.price, cur) }));
    if (lines.some((l) => !l.quantity || l.unit_price_minor === null)) throw new Error(t('Enter a valid quantity and unit price for every line.', 'Isi kuantitas dan harga satuan yang valid untuk setiap baris.'));
    const schedule = prop.schedule.map((s) => ({ title: s.title, amount_minor: toMinor(s.amount, cur) }));
    if (schedule.some((s) => !s.amount_minor)) throw new Error(t('Enter a valid amount for every payment.', 'Isi jumlah yang valid untuk setiap pembayaran.'));
    return { requirement_version_id: latestReq?.id, title: prop.title, scope: prop.scope, deliverables: prop.deliverables.split('\n').map((x) => x.trim()).filter(Boolean), currency: cur,
      line_items: lines, tax_minor: toMinor(prop.tax || '0', cur) ?? 0, payment_schedule: schedule, sla_terms: JSON.parse(prop.sla || '{}'), commercial_terms: JSON.parse(prop.commercial || '{}'), valid_until: prop.valid };
  };
  return <div className="mt-3 space-y-3 rounded-xl border border-[var(--egvox-border-default)] p-4">
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="font-bold">{d.code} · {d.company_legal_name}</h3>
      <p className="text-xs text-[var(--egvox-text-muted)]">{d.contact_person}{d.contact_role ? ' · ' + d.contact_role : ''} · {d.business_email}{d.organization_name ? ' · ' + d.organization_name : ''}</p></div><StatusPill value={d.status} /></div>
    <Stepper status={d.status} />
    {d.status_reason && <p className="text-xs text-[var(--egvox-text-muted)]">{t('Reason', 'Alasan')}: {d.status_reason}</p>}
    <Notice error={error} notice={notice} />
    <dl className="grid gap-2 text-xs sm:grid-cols-2"><div><dt className="text-[var(--egvox-text-muted)]">{t('Use case', 'Kasus penggunaan')}</dt><dd>{d.use_case}</dd></div>
      <div><dt className="text-[var(--egvox-text-muted)]">{t('Volume & deadline', 'Volume & tenggat')}</dt><dd>{d.estimated_quantity ?? '—'} {locale === 'id' ? (UNIT_ID[d.quantity_unit] || d.quantity_unit) : d.quantity_unit.replace('_', ' ')} · {d.deadline || '—'}</dd></div>
      <div><dt className="text-[var(--egvox-text-muted)]">{t('Locations', 'Lokasi')}</dt><dd>{(d.target_locations || []).join(', ') || '—'}</dd></div>
      <div><dt className="text-[var(--egvox-text-muted)]">{t('Budget range (private)', 'Rentang anggaran (privat)')}</dt><dd>{d.budget_currency ? `${money(d.budget_min_minor, d.budget_currency)} – ${money(d.budget_max_minor, d.budget_currency)}` : '—'}</dd></div>
      <div><dt className="text-[var(--egvox-text-muted)]">{t('Delivery format', 'Format pengiriman')}</dt><dd>{d.delivery_format || '—'}</dd></div>
      <div><dt className="text-[var(--egvox-text-muted)]">{t('Procurement', 'Procurement')}</dt><dd>{d.procurement_requirements || '—'}</dd></div></dl>

    {v.crm && !d.organization_id && <div className="flex flex-wrap items-center gap-2 rounded-lg border border-amber-300 p-3 text-xs"><span>{t('Link the verified enterprise organization before sending a proposal.', 'Tautkan organisasi enterprise terverifikasi sebelum mengirim proposal.')}</span>
      <input value={linkOrg} onChange={(e) => setLinkOrg(e.target.value)} className={input + ' mt-0 max-w-xs font-mono'} placeholder={t('Enterprise organization ID', 'ID organisasi enterprise')} />
      <button type="button" disabled={busy || linkOrg.trim().length !== 36} className={secondaryBtn} onClick={() => void act(() => post(`/crm/requests/${d.id}/link-organization`, { organization_id: linkOrg.trim() }), t('Organization linked.', 'Organisasi ditautkan.'))}>{t('Link', 'Tautkan')}</button></div>}
    {v.crm && !['contract_signed', 'disqualified', 'withdrawn'].includes(d.status) && <div className="flex flex-wrap items-center gap-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-3 text-xs">
      {d.status === 'lead_submitted' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/crm/requests/${d.id}/status`, { status: 'qualification', assign_to_me: true }), t('Lead qualified.', 'Lead dikualifikasi.'))}>{t('Qualify (assign to me)', 'Kualifikasi (tugaskan ke saya)')}</button>}
      {d.status === 'qualification' && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/crm/requests/${d.id}/status`, { status: 'discovery' }), t('Discovery started.', 'Discovery dimulai.'))}>{t('Start discovery', 'Mulai discovery')}</button>}
      <input value={statusReason} onChange={(e) => setStatusReason(e.target.value)} className={input + ' mt-0 max-w-xs'} placeholder={t('Disqualification reason', 'Alasan diskualifikasi')} />
      <button type="button" disabled={busy || statusReason.trim().length < 5} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/crm/requests/${d.id}/status`, { status: 'disqualified', reason: statusReason }), t('Lead disqualified.', 'Lead didiskualifikasi.'))}>{t('Disqualify', 'Diskualifikasi')}</button></div>}

    {v.crm && <section className="text-xs"><p className="font-semibold">{t('Discovery notes (internal)', 'Catatan discovery (internal)')}</p>
      {!['contract_signed', 'disqualified', 'withdrawn'].includes(d.status) && <div className="mt-2 grid gap-2 sm:grid-cols-[140px_120px_1fr_auto]">
        <select value={note.topic} onChange={(e) => setNote({ ...note, topic: e.target.value })} className={input + ' mt-0'}>{['use_case', 'data_scope', 'capture', 'annotation', 'quality', 'security', 'legal', 'procurement', 'timeline', 'budget', 'risk', 'other'].map((x) => <option key={x} value={x}>{x.replace('_', ' ')}</option>)}</select>
        <select value={note.source} onChange={(e) => setNote({ ...note, source: e.target.value })} className={input + ' mt-0'}>{['meeting', 'call', 'email', 'document', 'internal'].map((x) => <option key={x} value={x}>{x}</option>)}</select>
        <input value={note.body} onChange={(e) => setNote({ ...note, body: e.target.value })} className={input + ' mt-0'} placeholder={t('Structured finding', 'Temuan terstruktur')} />
        <button type="button" disabled={busy || note.body.trim().length < 5} className={secondaryBtn} onClick={() => void act(async () => { await post(`/crm/requests/${d.id}/notes`, note); setNote({ ...note, body: '' }); }, t('Note recorded.', 'Catatan tercatat.'))}>{t('Add', 'Tambah')}</button></div>}
      <ul className="mt-2 space-y-1">{d.notes.map((n) => <li key={n.id} className="rounded-lg border border-[var(--egvox-border-default)] p-2"><span className="font-semibold">{n.topic.replace('_', ' ')}</span> · {n.source} · {new Date(n.created_at).toLocaleString()} · {n.author || '—'}<p className="mt-1">{n.body}</p></li>)}</ul></section>}

    <section className="text-xs"><p className="font-semibold">{t('Requirement versions', 'Versi requirement')}</p>
      {d.requirements.map((r) => <details key={r.id} className="mt-1 rounded-lg border border-[var(--egvox-border-default)] p-2"><summary className="cursor-pointer">v{r.version} · <span className="font-mono">{r.specification_sha256.slice(0, 12)}…</span> · {r.confirmed_at ? t('confirmed', 'dikonfirmasi') : t('awaiting confirmation', 'menunggu konfirmasi')}{r.change_note ? ' · ' + r.change_note : ''}</summary>
        <pre className="mt-2 max-h-56 overflow-auto rounded bg-[var(--egvox-bg-subtle)] p-2 text-[11px]">{pretty(r.specification)}</pre></details>)}
      {!d.requirements.length && <p className="text-[var(--egvox-text-muted)]">{t('No requirement version yet.', 'Belum ada versi requirement.')}</p>}
      {v.decide && latestReq && !latestReq.confirmed_at && <button type="button" disabled={busy} className={primaryBtn + ' mt-2'} onClick={() => void act(() => post(`/enterprise/requirements/${latestReq.id}/confirm`, {}), t('Requirements confirmed.', 'Requirement dikonfirmasi.'))}>{t(`Confirm requirement v${latestReq.version}`, `Konfirmasi requirement v${latestReq.version}`)}</button>}
      {v.crm && ['discovery', 'requirements_defined', 'negotiation'].includes(d.status) && <div className="mt-2">
        <textarea value={spec} onChange={(e) => setSpec(e.target.value)} rows={6} className={input + ' font-mono text-[11px]'} placeholder='{"video_hours": 100, "capture": {...}}' />
        <div className="mt-1 flex gap-2"><input value={specNote} onChange={(e) => setSpecNote(e.target.value)} className={input + ' mt-0'} placeholder={t('Change note', 'Catatan perubahan')} />
          <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(async () => { await post(`/crm/requests/${d.id}/requirements`, { specification: JSON.parse(spec || '{}'), change_note: specNote }); setSpecNote(''); }, t('Requirement version published.', 'Versi requirement diterbitkan.'))}>{t('Publish version', 'Terbitkan versi')}</button></div></div>}</section>

    <section className="text-xs"><p className="font-semibold">{t('Proposals & quotations', 'Proposal & penawaran harga')}</p>
      {d.proposals.map((p) => <details key={p.id} className="mt-1 rounded-lg border border-[var(--egvox-border-default)] p-2" open={p.status === 'sent'}><summary className="cursor-pointer">v{p.version} · {p.title} · <StatusPill value={p.status} /> · <span className="font-semibold tabular-nums">{money(p.total_minor, p.currency)}</span> · {t('valid until', 'berlaku hingga')} {p.valid_until}</summary>
        <p className="mt-2">{p.scope}</p><ul className="mt-1 list-disc pl-5">{p.deliverables.map((x, i) => <li key={i}>{x}</li>)}</ul>
        <table className="mt-2 w-full text-left"><thead><tr className="text-[var(--egvox-text-muted)]"><th>{t('Item', 'Item')}</th><th>{t('Qty', 'Jml')}</th><th>{t('Unit price', 'Harga satuan')}</th><th className="text-right">{t('Amount', 'Jumlah')}</th></tr></thead>
          <tbody>{p.line_items.map((l, i) => <tr key={i} className="border-t border-[var(--egvox-border-default)]"><td className="py-1">{l.description}</td><td>{l.quantity_milli / 1000} {l.unit}</td><td>{money(l.unit_price_minor, p.currency)}</td><td className="text-right tabular-nums">{money(l.amount_minor, p.currency)}</td></tr>)}
            <tr className="border-t"><td colSpan={3}>{t('Tax', 'Pajak')}</td><td className="text-right tabular-nums">{money(p.tax_minor, p.currency)}</td></tr>
            <tr className="font-semibold"><td colSpan={3}>{t('Total', 'Total')}</td><td className="text-right tabular-nums">{money(p.total_minor, p.currency)}</td></tr></tbody></table>
        <p className="mt-2 font-semibold">{t('Payment schedule', 'Jadwal pembayaran')}</p><ul>{p.payment_schedule.map((s, i) => <li key={i}>{s.title}: {money(s.amount_minor, p.currency)}</li>)}</ul>
        <p className="mt-1">SLA: {Object.entries(p.sla_terms).map(([k, x]) => `${k}: ${String(x)}`).join(' · ') || '—'}</p>
        {p.decision_reason && <p className="mt-1 text-[#C43D3D]">{t('Decision note', 'Catatan keputusan')}: {p.decision_reason}</p>}
        {v.crm && p.status === 'draft' && <div className="mt-2 flex gap-2"><button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/crm/proposals/${p.id}/send`, {}), t('Proposal sent.', 'Proposal dikirim.'))}>{t('Send to enterprise', 'Kirim ke enterprise')}</button>
          <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => post(`/crm/proposals/${p.id}/withdraw`, { reason: 'Revised before sending' }), t('Draft withdrawn.', 'Draf ditarik.'))}>{t('Withdraw draft', 'Tarik draf')}</button></div>}
        {v.crm && p.status === 'sent' && <button type="button" disabled={busy} className={secondaryBtn + ' mt-2'} onClick={() => void act(() => post(`/crm/proposals/${p.id}/withdraw`, { reason: 'Withdrawn for revision' }), t('Proposal withdrawn.', 'Proposal ditarik.'))}>{t('Withdraw for revision', 'Tarik untuk revisi')}</button>}
      </details>)}
      {!d.proposals.length && <p className="text-[var(--egvox-text-muted)]">{t('No proposal yet.', 'Belum ada proposal.')}</p>}
      {v.decide && sent && <div className="mt-2 flex flex-wrap gap-2"><button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/enterprise/proposals/${sent.id}/decision`, { decision: 'accepted' }, true), t('Proposal accepted. EgvoX prepares the contract.', 'Proposal diterima. EgvoX menyiapkan kontrak.'))}>{t(`Accept proposal v${sent.version}`, `Terima proposal v${sent.version}`)}</button>
        <input value={declineReason} onChange={(e) => setDeclineReason(e.target.value)} className={input + ' mt-0 max-w-sm'} placeholder={t('Reason for declining', 'Alasan penolakan')} />
        <button type="button" disabled={busy || declineReason.trim().length < 5} className={secondaryBtn} onClick={() => void act(() => post(`/enterprise/proposals/${sent.id}/decision`, { decision: 'declined', reason: declineReason }, true), t('Proposal declined; EgvoX will revise it.', 'Proposal ditolak; EgvoX akan merevisinya.'))}>{t('Decline', 'Tolak')}</button></div>}
      {v.crm && ['requirements_defined', 'negotiation'].includes(d.status) && latestReq?.confirmed_at && <div className="mt-3 space-y-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-3">
        <p className="font-semibold">{t(`New proposal (quotes requirement v${latestReq.version})`, `Proposal baru (mengutip requirement v${latestReq.version})`)}</p>
        <div className="grid gap-2 sm:grid-cols-3"><input value={prop.title} onChange={(e) => setProp({ ...prop, title: e.target.value })} className={input + ' mt-0'} placeholder={t('Title', 'Judul')} />
          <select value={prop.currency} onChange={(e) => setProp({ ...prop, currency: e.target.value })} className={input + ' mt-0'}><option value="USD">USD</option><option value="IDR">IDR</option></select>
          <label className="flex items-center gap-1">{t('Valid until', 'Berlaku hingga')}<input type="date" value={prop.valid} onChange={(e) => setProp({ ...prop, valid: e.target.value })} className={input + ' mt-0'} /></label></div>
        <textarea value={prop.scope} onChange={(e) => setProp({ ...prop, scope: e.target.value })} rows={2} className={input} placeholder={t('Scope', 'Lingkup')} />
        <textarea value={prop.deliverables} onChange={(e) => setProp({ ...prop, deliverables: e.target.value })} rows={2} className={input} placeholder={t('Deliverables (one per line)', 'Deliverable (satu per baris)')} />
        {prop.lines.map((l, i) => <div key={i} className="grid gap-2 sm:grid-cols-[1fr_110px_90px_120px]"><input value={l.description} onChange={(e) => setProp({ ...prop, lines: prop.lines.map((x, j) => j === i ? { ...x, description: e.target.value } : x) })} className={input + ' mt-0'} placeholder={t('Line item', 'Item baris')} />
          <input value={l.unit} onChange={(e) => setProp({ ...prop, lines: prop.lines.map((x, j) => j === i ? { ...x, unit: e.target.value } : x) })} className={input + ' mt-0'} placeholder={t('Unit', 'Satuan')} />
          <input value={l.quantity} onChange={(e) => setProp({ ...prop, lines: prop.lines.map((x, j) => j === i ? { ...x, quantity: e.target.value } : x) })} className={input + ' mt-0'} placeholder={t('Qty', 'Jml')} inputMode="decimal" />
          <input value={l.price} onChange={(e) => setProp({ ...prop, lines: prop.lines.map((x, j) => j === i ? { ...x, price: e.target.value } : x) })} className={input + ' mt-0'} placeholder={t('Unit price', 'Harga satuan')} inputMode="decimal" /></div>)}
        <button type="button" className={secondaryBtn} onClick={() => setProp({ ...prop, lines: [...prop.lines, { description: '', unit: 'unit', quantity: '', price: '' }] })}>{t('+ Line', '+ Baris')}</button>
        <label className="flex items-center gap-2">{t('Tax', 'Pajak')}<input value={prop.tax} onChange={(e) => setProp({ ...prop, tax: e.target.value })} className={input + ' mt-0 w-32'} inputMode="decimal" /></label>
        {prop.schedule.map((s, i) => <div key={i} className="grid gap-2 sm:grid-cols-[1fr_140px]"><input value={s.title} onChange={(e) => setProp({ ...prop, schedule: prop.schedule.map((x, j) => j === i ? { ...x, title: e.target.value } : x) })} className={input + ' mt-0'} placeholder={t('Payment milestone', 'Milestone pembayaran')} />
          <input value={s.amount} onChange={(e) => setProp({ ...prop, schedule: prop.schedule.map((x, j) => j === i ? { ...x, amount: e.target.value } : x) })} className={input + ' mt-0'} placeholder={t('Amount', 'Jumlah')} inputMode="decimal" /></div>)}
        <button type="button" className={secondaryBtn} onClick={() => setProp({ ...prop, schedule: [...prop.schedule, { title: '', amount: '' }] })}>{t('+ Payment', '+ Pembayaran')}</button>
        <div className="grid gap-2 sm:grid-cols-2"><label>{t('SLA terms (JSON)', 'Ketentuan SLA (JSON)')}<textarea value={prop.sla} onChange={(e) => setProp({ ...prop, sla: e.target.value })} rows={3} className={input + ' font-mono text-[11px]'} /></label>
          <label>{t('Commercial terms (JSON)', 'Ketentuan komersial (JSON)')}<textarea value={prop.commercial} onChange={(e) => setProp({ ...prop, commercial: e.target.value })} rows={3} className={input + ' font-mono text-[11px]'} /></label></div>
        <button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/crm/requests/${d.id}/proposals`, buildProposal()), t('Proposal drafted; totals were computed by the server.', 'Proposal disusun; total dihitung oleh server.'))}>{t('Create proposal draft', 'Buat draf proposal')}</button></div>}</section>

    <section className="text-xs"><p className="font-semibold">{t('Contract', 'Kontrak')}</p>
      {v.crm && d.status === 'contract_pending' && !c && <div className="mt-2 grid gap-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-3 sm:grid-cols-3">
        <label>{t('Effective date', 'Tanggal berlaku')}<input type="date" value={contract.effective} onChange={(e) => setContract({ ...contract, effective: e.target.value })} className={input} /></label>
        <label>{t('End date', 'Tanggal berakhir')}<input type="date" value={contract.end} onChange={(e) => setContract({ ...contract, end: e.target.value })} className={input} /></label>
        <label>{t('Payment terms (days)', 'Termin pembayaran (hari)')}<input type="number" min={0} max={180} value={contract.days} onChange={(e) => setContract({ ...contract, days: Number(e.target.value) })} className={input} /></label>
        <label className="flex items-center gap-2"><input type="checkbox" checked={contract.po_required} onChange={(e) => setContract({ ...contract, po_required: e.target.checked })} />{t('Purchase order required', 'Purchase order wajib')}</label>
        <label>{t('Governing law', 'Hukum yang berlaku')}<input value={contract.law} onChange={(e) => setContract({ ...contract, law: e.target.value })} className={input} /></label>
        <label className="sm:col-span-3">{t('Clauses (one per line)', 'Klausul (satu per baris)')}<textarea value={contract.clauses} onChange={(e) => setContract({ ...contract, clauses: e.target.value })} rows={3} className={input} /></label>
        <button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/crm/requests/${d.id}/contract`, { effective_date: contract.effective || null, end_date: contract.end || null, po_required: contract.po_required, payment_terms_days: contract.days,
          clauses: contract.clauses.split('\n').map((x) => x.trim()).filter(Boolean), governing_law: contract.law }), t('Contract drafted from the accepted proposal.', 'Kontrak disusun dari proposal yang diterima.'))}>{t('Draft contract', 'Susun kontrak')}</button></div>}
      {c ? <div className="mt-2 space-y-2 rounded-lg border border-[var(--egvox-border-default)] p-3">
        <p className="font-semibold">{c.contract_number} · <StatusPill value={c.status} /> · <span className="tabular-nums">{money(c.total_minor, c.currency)}</span></p>
        <p>{t('Effective', 'Berlaku')} {c.effective_date || '—'} → {c.end_date || '—'} · {t('Payment terms', 'Termin pembayaran')} {c.payment_terms_days} {t('days', 'hari')} · PO {c.po_required ? t('required', 'wajib') : t('not required', 'tidak wajib')}{c.po_number ? ` · ${c.po_number}` : ''}</p>
        {c.terms_sha256 && <p className="font-mono text-[11px]">{t('Terms digest', 'Digest ketentuan')}: {c.terms_sha256}</p>}
        <p>{t('EgvoX signature', 'Tanda tangan EgvoX')}: {c.platform_signed_at ? `${c.platform_signer_name} · ${new Date(c.platform_signed_at).toLocaleString()}` : '—'} · {t('Enterprise signature', 'Tanda tangan enterprise')}: {c.enterprise_signed_at ? `${c.enterprise_signer_name} · ${new Date(c.enterprise_signed_at).toLocaleString()}` : '—'}</p>
        {c.status === 'draft' && (v.crm || v.sign) && <div className="grid gap-2 sm:grid-cols-2">{(['billing_entity', 'billing_address', 'tax_id', 'procurement_contact_name', 'procurement_contact_email', 'supplier_registration_ref'] as const).map((k) =>
          <label key={k}>{({ billing_entity: t('Billing entity', 'Entitas penagihan'), billing_address: t('Billing address', 'Alamat penagihan'), tax_id: t('Tax ID', 'NPWP / Tax ID'), procurement_contact_name: t('Procurement contact', 'Kontak procurement'),
            procurement_contact_email: t('Procurement email', 'Email procurement'), supplier_registration_ref: t('Supplier registration ref.', 'Ref. registrasi pemasok') })[k]}<input value={proc[k] || ''} onChange={(e) => setProc({ ...proc, [k]: e.target.value })} className={input} /></label>)}
          <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi(`/crm/contracts/${c.id}`, { method: 'PATCH', body: JSON.stringify(proc) }), t('Procurement details saved.', 'Detail procurement disimpan.'))}>{t('Save procurement details', 'Simpan detail procurement')}</button></div>}
        {c.status === 'draft' && v.crm && <div className="flex gap-2"><button type="button" disabled={busy} className={primaryBtn} onClick={() => void act(() => post(`/crm/contracts/${c.id}/send-for-signature`, {}), t('Contract frozen and sent for signature.', 'Kontrak dibekukan dan dikirim untuk ditandatangani.'))}>{t('Send for signature', 'Kirim untuk ditandatangani')}</button>
          <button type="button" disabled={busy} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/crm/contracts/${c.id}/cancel`, { reason: 'Canceled to renegotiate terms' }), t('Contract canceled.', 'Kontrak dibatalkan.'))}>{t('Cancel', 'Batalkan')}</button></div>}
        {c.status === 'pending_signature' && ((v.approver && !c.platform_signed_at) || (v.sign && !c.enterprise_signed_at)) && <div className="grid gap-2 sm:grid-cols-[1fr_1fr_auto]">
          <input value={sign.name} onChange={(e) => setSign({ ...sign, name: e.target.value })} className={input + ' mt-0'} placeholder={t('Signer full name', 'Nama lengkap penanda tangan')} />
          <input value={sign.title} onChange={(e) => setSign({ ...sign, title: e.target.value })} className={input + ' mt-0'} placeholder={t('Signer title', 'Jabatan penanda tangan')} />
          <button type="button" disabled={busy || sign.name.trim().length < 2 || sign.title.trim().length < 2} className={primaryBtn} onClick={() => void act(() => post(`/crm/contracts/${c.id}/sign`, { signer_name: sign.name, signer_title: sign.title, terms_sha256: c.terms_sha256 }, true), t('Signature recorded.', 'Tanda tangan tercatat.'))}>{t('Sign contract', 'Tandatangani kontrak')}</button>
          <p className="text-[11px] text-[var(--egvox-text-muted)] sm:col-span-3">{t('Signing records your acceptance of the exact terms digest above in EgvoX. It is not a qualified electronic signature.', 'Penandatanganan mencatat persetujuan Anda atas digest ketentuan di atas di EgvoX. Ini bukan tanda tangan elektronik tersertifikasi.')}</p></div>}
        {['pending_signature', 'signed'].includes(c.status) && c.po_required && !c.po_number && (v.crm || v.sign) && <div className="grid gap-2 sm:grid-cols-[1fr_160px_auto]">
          <input value={po.number} onChange={(e) => setPo({ ...po, number: e.target.value })} className={input + ' mt-0'} placeholder={t('PO number', 'Nomor PO')} />
          <input value={po.amount} onChange={(e) => setPo({ ...po, amount: e.target.value })} className={input + ' mt-0'} placeholder={t('PO amount', 'Nilai PO')} inputMode="decimal" />
          <button type="button" disabled={busy || !po.number.trim()} className={secondaryBtn} onClick={() => void act(() => post(`/crm/contracts/${c.id}/purchase-order`, { po_number: po.number, po_amount_minor: po.amount ? toMinor(po.amount, c.currency) : null }), t('Purchase order recorded.', 'Purchase order tercatat.'))}>{t('Record PO', 'Catat PO')}</button></div>}
      </div> : !(v.crm && d.status === 'contract_pending') && <p className="text-[var(--egvox-text-muted)]">{t('No contract yet.', 'Belum ada kontrak.')}</p>}</section>

    {d.organization_id && v.sign && !['contract_signed', 'disqualified', 'withdrawn'].includes(d.status) && <button type="button" disabled={busy} className={secondaryBtn + ' text-[#C43D3D]'} onClick={() => void act(() => post(`/crm/requests/${d.id}/withdraw`, { reason: 'Withdrawn by the enterprise' }), t('Request withdrawn.', 'Permintaan ditarik.'))}>{t('Withdraw request', 'Tarik permintaan')}</button>}
    {v.crm && d.events.length > 0 && <details className="text-xs"><summary className="cursor-pointer font-semibold">{t('Pipeline history', 'Riwayat pipeline')}</summary><ul className="mt-1">{d.events.map((e, i) => <li key={i}>{new Date(e.created_at).toLocaleString()} · {e.action}{e.to_status ? ` → ${e.to_status}` : ''}</li>)}</ul></details>}
  </div>;
};

// ------------------------------------------------------------------------------------------- enterprise workspace
const EMPTY = { company_legal_name: '', country_code: '', website: '', business_email: '', contact_person: '', contact_role: '', use_case: '', activity_categories: '',
  estimated_quantity: '', quantity_unit: 'video_hours', target_locations: '', capture: '', annotation: '', metadata: '', delivery_format: '', security_requirements: '', deadline: '',
  budget_currency: 'USD', budget_min: '', budget_max: '', procurement_requirements: '', legal_compliance_needs: '' };

export const EnterpriseRequestsView: React.FC = () => {
  const { t } = useT();
  const [org, setOrg] = useState<Org | null>(null); const [rows, setRows] = useState<RequestRow[] | null>(null); const [open, setOpen] = useState(''); const [form, setForm] = useState(EMPTY);
  const [showForm, setShowForm] = useState(false); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const loadRows = useCallback(async (orgId: string) => setRows((await egvoxApi<{ items: RequestRow[] }>(`/enterprise/organizations/${orgId}/requests`)).items || []), []);
  useEffect(() => { let active = true; void (async () => { try { const o = await activeEnterpriseOrg(); if (!active) return; setOrg(o); if (o) await loadRows(o.id); else setRows([]); }
    catch (e) { if (active) { setError(errorText(e, t('Unable to load enterprise requests', 'Tidak dapat memuat permintaan enterprise'))); setRows([]); } } })(); return () => { active = false; }; }, [loadRows, t]);
  const submit = async () => { if (!org) return; setError(''); try {
    const cur = form.budget_currency; const jsonOr = (s: string) => (s.trim() ? JSON.parse(s) : {});
    const r = await post<{ id: string }>(`/enterprise/organizations/${org.id}/requests`, { company_legal_name: form.company_legal_name, country_code: form.country_code.toUpperCase(),
      website: form.website || null, business_email: form.business_email, contact_person: form.contact_person, contact_role: form.contact_role, use_case: form.use_case,
      activity_categories: form.activity_categories.split(',').map((x) => x.trim()).filter(Boolean), estimated_quantity: form.estimated_quantity ? Number(form.estimated_quantity) : null,
      quantity_unit: form.quantity_unit, target_locations: form.target_locations.split(',').map((x) => x.trim()).filter(Boolean), capture_requirements: jsonOr(form.capture),
      annotation_requirements: jsonOr(form.annotation), metadata_requirements: jsonOr(form.metadata), delivery_format: form.delivery_format, security_requirements: form.security_requirements,
      deadline: form.deadline || null, budget_currency: form.budget_min || form.budget_max ? cur : null, budget_min_minor: form.budget_min ? toMinor(form.budget_min, cur) : null,
      budget_max_minor: form.budget_max ? toMinor(form.budget_max, cur) : null, procurement_requirements: form.procurement_requirements, legal_compliance_needs: form.legal_compliance_needs });
    setForm(EMPTY); setShowForm(false); setOpen(r.id); setNotice(t('Request submitted. EgvoX partnerships will qualify it.', 'Permintaan dikirim. Tim kemitraan EgvoX akan mengkualifikasinya.')); await loadRows(org.id);
  } catch (e) { setError(errorText(e, t('Submission failed', 'Pengajuan gagal'))); } };
  if (!rows) return <LoadingBlock />;
  if (!org) return <section className={card}><p className="text-sm">{t('Select an active enterprise organization to submit data requests.', 'Pilih organisasi enterprise aktif untuk mengajukan permintaan data.')}</p></section>;
  const f = (k: keyof typeof EMPTY, label: string, props: Record<string, unknown> = {}) => <label className="text-xs font-semibold">{label}<input value={form[k]} onChange={(e) => setForm({ ...form, [k]: e.target.value })} className={input} {...props} /></label>;
  const ta = (k: keyof typeof EMPTY, label: string, ph = '') => <label className="text-xs font-semibold md:col-span-2">{label}<textarea value={form[k]} onChange={(e) => setForm({ ...form, [k]: e.target.value })} rows={2} className={input} placeholder={ph} /></label>;
  return <div className="space-y-4">
    <section className={card}><div className="flex flex-wrap items-center justify-between gap-2"><div><h2 className="font-bold">{t('Enterprise data requests', 'Permintaan data enterprise')}</h2>
      <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{t('EgvoX scopes, quotes and delivers your dataset through a managed Official Project. You do not recruit marketplace freelancers directly.', 'EgvoX menyusun lingkup, penawaran harga, dan pengiriman dataset Anda melalui Official Project terkelola. Anda tidak merekrut freelancer marketplace secara langsung.')}</p></div>
      <button type="button" className={primaryBtn} onClick={() => setShowForm(!showForm)}>{showForm ? t('Close form', 'Tutup formulir') : t('New request', 'Permintaan baru')}</button></div>
      <Notice error={error} notice={notice} />
      {showForm && <div className="mt-3 grid gap-3 md:grid-cols-2">
        {f('company_legal_name', t('Company legal name', 'Nama legal perusahaan'))}{f('country_code', t('Country code (ISO)', 'Kode negara (ISO)'), { maxLength: 2, placeholder: 'SG' })}
        {f('website', t('Website', 'Situs web'))}{f('business_email', t('Business email', 'Email bisnis'), { type: 'email' })}
        {f('contact_person', t('Contact person', 'Narahubung'))}{f('contact_role', t('Contact role', 'Jabatan narahubung'))}
        {ta('use_case', t('Business use case', 'Kasus penggunaan bisnis'))}
        {f('activity_categories', t('Activity categories (comma-separated)', 'Kategori aktivitas (pisahkan koma)'))}{f('target_locations', t('Target countries/locations (comma-separated)', 'Negara/lokasi target (pisahkan koma)'))}
        <div className="grid grid-cols-2 gap-2">{f('estimated_quantity', t('Estimated quantity', 'Perkiraan kuantitas'), { inputMode: 'decimal' })}
          <label className="text-xs font-semibold">{t('Unit', 'Satuan')}<select value={form.quantity_unit} onChange={(e) => setForm({ ...form, quantity_unit: e.target.value })} className={input}>{['video_hours', 'clips', 'sessions', 'tasks', 'frames'].map((u) => <option key={u} value={u}>{u.replace('_', ' ')}</option>)}</select></label></div>
        {f('deadline', t('Deadline', 'Tenggat'), { type: 'date' })}
        {ta('capture', t('Device & capture specification (JSON, optional)', 'Spesifikasi perangkat & capture (JSON, opsional)'), '{"mounting": "head", "resolution": "1080p"}')}
        {ta('annotation', t('Annotation types & schema (JSON, optional)', 'Jenis & skema anotasi (JSON, opsional)'), '{"types": ["action_recognition"]}')}
        {ta('metadata', t('Metadata requirements (JSON, optional)', 'Requirement metadata (JSON, opsional)'))}
        {f('delivery_format', t('Delivery format', 'Format pengiriman'))}{f('security_requirements', t('Security requirements', 'Requirement keamanan'))}
        <div className="grid grid-cols-3 gap-2"><label className="text-xs font-semibold">{t('Budget currency', 'Mata uang anggaran')}<select value={form.budget_currency} onChange={(e) => setForm({ ...form, budget_currency: e.target.value })} className={input}><option value="USD">USD</option><option value="IDR">IDR</option></select></label>
          {f('budget_min', t('Budget min', 'Anggaran min'), { inputMode: 'decimal' })}{f('budget_max', t('Budget max', 'Anggaran maks'), { inputMode: 'decimal' })}</div>
        {f('procurement_requirements', t('Procurement / PO requirements', 'Requirement procurement / PO'))}
        {ta('legal_compliance_needs', t('Legal / compliance needs', 'Kebutuhan legal / kepatuhan'))}
        <button type="button" disabled={form.use_case.trim().length < 20 || !form.company_legal_name || form.country_code.length !== 2} onClick={() => void submit()} className={primaryBtn + ' md:col-span-2'}>{t('Submit request', 'Kirim permintaan')}</button></div>}</section>
    <section className={card}><h2 className="font-bold">{t('Requests, proposals & contracts', 'Permintaan, proposal & kontrak')}</h2>
      {!rows.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No requests yet.', 'Belum ada permintaan.')}</p>}
      <div className="mt-3 space-y-2">{rows.map((r) => <div key={r.id}><button type="button" onClick={() => setOpen(open === r.id ? '' : r.id)} className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
        <span><span className="font-semibold">{r.code}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{r.use_case.slice(0, 90)}{r.use_case.length > 90 ? '…' : ''}</span></span>
        <span className="flex items-center gap-2">{r.proposal_status && <StatusPill value={r.proposal_status} />}{r.contract_status && <StatusPill value={r.contract_status} />}<StatusPill value={r.status} /></span></button>
        {open === r.id && <RequestDetail requestId={r.id} onChanged={() => void loadRows(org.id)} />}</div>)}</div></section>
  </div>;
};

// ------------------------------------------------------------------------------------------- platform CRM pipeline
export const CrmPipelineView: React.FC = () => {
  const { t, locale } = useT();
  const [status, setStatus] = useState(''); const [data, setData] = useState<{ items: RequestRow[]; counts: Record<string, number>; open_inquiries: { id: string; company_name: string; country: string; contact_person: string; domain_category: string; estimated_volume: string; created_at: string }[] } | null>(null);
  const [overview, setOverview] = useState<Record<string, number> | null>(null); const [open, setOpen] = useState(''); const [convert, setConvert] = useState<Record<string, string>>({});
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const load = useCallback(async () => { try { setData(await egvoxApi(`/crm/requests${status ? '?status=' + status : ''}`)); setOverview(await egvoxApi('/crm/overview')); }
    catch (e) { setError(errorText(e, t('Unable to load the CRM pipeline', 'Tidak dapat memuat pipeline CRM'))); setData({ items: [], counts: {}, open_inquiries: [] }); } }, [status, t]);
  useEffect(() => { let active = true; void (async () => { if (active) await load(); })(); return () => { active = false; }; }, [load]);
  const doConvert = async (iid: string) => { setError(''); try { const r = await post<{ id: string }>(`/crm/inquiries/${iid}/convert`, { country_code: (convert[iid] || '').toUpperCase() }); setOpen(r.id); setNotice(t('Inquiry converted into a lead.', 'Inquiry dikonversi menjadi lead.')); await load(); }
    catch (e) { setError(errorText(e, t('Conversion failed', 'Konversi gagal'))); } };
  if (!data) return <LoadingBlock />;
  return <div className="space-y-4">
    {overview && <section className="grid gap-3 sm:grid-cols-5">{[['open_leads', t('Open leads', 'Lead terbuka')], ['open_inquiries', t('Open inquiries', 'Inquiry terbuka')], ['proposals_awaiting_decision', t('Proposals awaiting decision', 'Proposal menunggu keputusan')],
      ['contracts_pending_signature', t('Pending signature', 'Menunggu tanda tangan')], ['contracts_signed', t('Signed contracts', 'Kontrak ditandatangani')]].map(([k, l]) =>
      <div key={k} className={card}><p className="text-xs text-[var(--egvox-text-muted)]">{l}</p><p className="mt-1 text-2xl font-bold tabular-nums">{overview[k] ?? 0}</p></div>)}</section>}
    <section className={card}><h2 className="font-bold">{t('Public inquiries to convert', 'Inquiry publik untuk dikonversi')}</h2><Notice error={error} notice={notice} />
      {!data.open_inquiries.length && <p className="mt-2 text-sm text-[var(--egvox-text-muted)]">{t('No open inquiries.', 'Tidak ada inquiry terbuka.')}</p>}
      <div className="mt-2 space-y-2">{data.open_inquiries.map((i) => <div key={i.id} className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-sm">
        <span><span className="font-semibold">{i.company_name}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{i.country} · {i.contact_person} · {i.domain_category} · {i.estimated_volume} · {new Date(i.created_at).toLocaleDateString(locale)}</span></span>
        <span className="flex items-center gap-2"><input value={convert[i.id] || ''} onChange={(e) => setConvert({ ...convert, [i.id]: e.target.value })} maxLength={2} className={input + ' mt-0 w-20'} placeholder="ISO" />
          <button type="button" disabled={(convert[i.id] || '').length !== 2} className={secondaryBtn} onClick={() => void doConvert(i.id)}>{t('Convert to lead', 'Konversi ke lead')}</button></span></div>)}</div></section>
    <section className={card}><div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-bold">{t('Enterprise lead pipeline', 'Pipeline lead enterprise')}</h2>
      <select value={status} onChange={(e) => setStatus(e.target.value)} className="rounded-lg border bg-[var(--egvox-bg-canvas)] p-2 text-xs"><option value="">{t('All stages', 'Semua tahap')}</option>
        {[...STAGES, 'disqualified', 'withdrawn'].map((s) => <option key={s} value={s}>{statusLabel(s, locale)} ({data.counts[s] ?? 0})</option>)}</select></div>
      {!data.items.length && <p className="mt-3 rounded-xl border border-dashed p-5 text-center text-sm text-[var(--egvox-text-muted)]">{t('No leads at this stage.', 'Tidak ada lead pada tahap ini.')}</p>}
      <div className="mt-3 space-y-2">{data.items.map((r) => <div key={r.id}><button type="button" onClick={() => setOpen(open === r.id ? '' : r.id)} className="flex w-full flex-wrap items-center justify-between gap-2 rounded-xl border border-[var(--egvox-border-default)] p-3 text-left text-sm hover:bg-[var(--egvox-bg-subtle)]">
        <span><span className="font-semibold">{r.code} · {r.company_legal_name}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{r.country_code} · {r.source === 'public_inquiry' ? t('public inquiry', 'inquiry publik') : t('enterprise workspace', 'workspace enterprise')} · {t('owner', 'pemilik')} {r.owner_name || '—'} · {new Date(r.updated_at).toLocaleString()}</span></span>
        <StatusPill value={r.status} /></button>{open === r.id && <RequestDetail requestId={r.id} onChanged={() => void load()} />}</div>)}</div></section>
  </div>;
};
