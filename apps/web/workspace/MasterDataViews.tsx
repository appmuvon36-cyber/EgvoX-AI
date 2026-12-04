'use client';
// Super Admin master data hub. Every list is read from FastAPI; nothing is seeded or estimated here.
// Deletion is offered only after the API confirms the entry is unused; otherwise the entry is deactivated.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { OrganizationDirectory, UserDirectory } from './DirectoryViews';
import { OfficialProjectsConsole } from './OfficialViews';
import { ReferralAdminView } from './ReferralViews';
import { card, formatMinor, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill, toMinor } from './recruitment-ui';

type Summary = Record<string, number>;
type TaxNode = { id: string; parent_id: string | null; slug: string; level: number; label_en: string; label_id: string; sensitive: boolean; status: string; sort_order: number; policy_reviewed_at: string | null };
type Reason = { code: string; label_en: string; label_id: string; decisions: string[]; status: string; sort_order: number; layer?: string };
type ServiceType = { code: string; label_en: string; label_id: string; geometry: string; active: boolean };
type Policy = { region: string; currency: string; policy: { min_amount_minor: number; dual_control_threshold_minor: number; destination_cooling_off_hours: number; updated_at: string } | null };
type Tab = 'users' | 'organizations' | 'official' | 'referral' | 'taxonomy' | 'qa' | 'annotation' | 'service' | 'payout' | 'reference';

const errText = (e: unknown) => (e instanceof Error ? e.message : String(e));

function useAction(reload: () => Promise<void>) {
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const act = useCallback(async (fn: () => Promise<unknown>, ok: string) => {
    setBusy(true); setError(''); setNotice('');
    try { await fn(); setNotice(ok); await reload(); } catch (e) { setError(errText(e)); } finally { setBusy(false); }
  }, [reload]);
  return { error, notice, busy, act, setError };
}

const json = (method: string, body?: unknown) => ({ method, body: body === undefined ? undefined : JSON.stringify(body) });

export function MasterDataHub({ onOpenModule }: { onOpenModule?: (module: string) => void }) {
  const { locale } = useAppState(); const id = locale === 'id';
  const [tab, setTab] = useState<Tab>('users');
  const [summary, setSummary] = useState<Summary | null>(null); const [summaryError, setSummaryError] = useState('');
  const loadSummary = useCallback(async () => {
    try { setSummary(await egvoxApi<Summary>('/admin/master-data/summary')); setSummaryError(''); } catch (e) { setSummaryError(errText(e)); }
  }, []);
  useEffect(() => { void Promise.resolve().then(loadSummary); }, [loadSummary]);
  const tabs: [Tab, string, string][] = [
    ['users', 'Pengguna', 'Users'], ['organizations', 'Organisasi (vendor & enterprise)', 'Organizations (vendors & enterprises)'],
    ['official', 'Rekrutmen Official EgvoX', 'Official EgvoX recruitment'],
    ['referral', 'Program Referral', 'Referral program'],
    ['taxonomy', 'Taksonomi aktivitas', 'Activity taxonomy'], ['qa', 'Kode alasan QA', 'QA reason codes'],
    ['annotation', 'Kode alasan anotasi', 'Annotation reason codes'], ['service', 'Jenis layanan anotasi', 'Annotation service types'],
    ['payout', 'Kebijakan payout', 'Payout policy'], ['reference', 'Referensi lainnya', 'Other references']];
  const tiles: [string, string, string][] = [
    ['taxonomy_active', 'Taksonomi aktif', 'Active taxonomy'], ['taxonomy_sensitive_inactive', 'Sensitif nonaktif', 'Sensitive inactive'],
    ['qa_reason_codes', 'Kode alasan QA', 'QA reason codes'], ['annotation_reason_codes', 'Kode alasan anotasi', 'Annotation reason codes'],
    ['countries', 'Negara', 'Countries'], ['payout_policies', 'Kebijakan payout', 'Payout policies']];
  return <div className="space-y-4">
    <section className={card}>
      <h2 className="text-lg font-bold">{id ? 'Data master' : 'Master data'}</h2>
      <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Kelola pengguna, organisasi, dan data referensi platform. Setiap perubahan tercatat di audit log. Entri yang sudah dipakai tidak dapat dihapus, hanya dinonaktifkan. Aksi ini memerlukan sesi MFA yang baru.' : 'Manage users, organizations and platform reference data. Every change is written to the audit log. Entries in use cannot be deleted, only deactivated. These actions need a recent MFA session.'}</p>
      <Notice error={summaryError} />
      {summary && <div className="mt-4 grid grid-cols-2 gap-3 md:grid-cols-6">{tiles.map(([k, i, e]) => <div key={k} className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-xs text-[var(--egvox-text-secondary)]">{id ? i : e}</p><p className="mt-1 text-xl font-bold tabular-nums">{summary[k] ?? 0}</p></div>)}</div>}
      <div className="mt-4 flex flex-wrap gap-2" role="tablist">{tabs.map(([k, i, e]) => <button key={k} type="button" role="tab" aria-selected={tab === k} onClick={() => setTab(k)} className={tab === k ? primaryBtn : secondaryBtn}>{id ? i : e}</button>)}</div>
    </section>
    {tab === 'users' && <UserDirectory />}
    {tab === 'organizations' && <OrganizationDirectory onOpenModule={onOpenModule} />}
    {tab === 'official' && <OfficialProjectsConsole />}
    {tab === 'referral' && <ReferralAdminView />}
    {tab === 'taxonomy' && <TaxonomyMaster id={id} onChange={loadSummary} />}
    {tab === 'qa' && <ReasonMaster key="qa" id={id} kind="qa" onChange={loadSummary} />}
    {tab === 'annotation' && <ReasonMaster key="annotation" id={id} kind="annotation" onChange={loadSummary} />}
    {tab === 'service' && <ServiceTypeMaster id={id} />}
    {tab === 'payout' && <PayoutPolicyMaster id={id} locale={locale} onChange={loadSummary} />}
    {tab === 'reference' && <section className={card}>
      <h3 className="font-semibold">{id ? 'Referensi yang dikelola di Konfigurasi Sistem' : 'References managed in System Configuration'}</h3>
      <p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Negara, bahasa, kapabilitas penyedia pembayaran, dokumen legal, dan kebijakan komisi diedit di modul Konfigurasi Sistem agar aturan validasinya tetap satu tempat.' : 'Countries, locales, payment provider capabilities, legal documents and commission policies are edited in the System Configuration module so their validation rules stay in one place.'}</p>
      <ul className="mt-3 grid gap-2 text-sm md:grid-cols-2">{([['countries', 'Negara', 'Countries'], ['locales', 'Bahasa', 'Locales'], ['provider_capabilities', 'Kapabilitas penyedia', 'Provider capabilities'], ['legal_documents', 'Dokumen legal', 'Legal documents']] as [string, string, string][]).map(([k, i, e]) =>
        <li key={k} className="flex items-center justify-between rounded-lg border border-[var(--egvox-border-default)] p-3"><span>{id ? i : e}</span><span className="font-semibold tabular-nums">{summary?.[k] ?? '—'}</span></li>)}</ul>
      {onOpenModule && <button type="button" className={`${primaryBtn} mt-3`} onClick={() => onOpenModule('config')}>{id ? 'Buka Konfigurasi Sistem' : 'Open System Configuration'}</button>}
    </section>}
  </div>;
}

function DeleteButton({ id, kind, entryKey, onDelete, busy }: { id: boolean; kind: string; entryKey: string; onDelete: () => void; busy: boolean }) {
  const [state, setState] = useState<'idle' | 'checking' | 'confirm' | 'in_use'>('idle'); const [refs, setRefs] = useState(0);
  const check = async () => {
    setState('checking');
    try { const r = await egvoxApi<{ references: number; deletable: boolean }>(`/admin/master-data/usage?kind=${kind}&key=${encodeURIComponent(entryKey)}`); setRefs(r.references); setState(r.deletable ? 'confirm' : 'in_use'); }
    catch { setState('idle'); }
  };
  if (state === 'confirm') return <span className="flex items-center gap-1"><button type="button" disabled={busy} className={`${secondaryBtn} border-[#ec4647] text-[#c62828]`} onClick={() => { setState('idle'); onDelete(); }}>{id ? 'Ya, hapus' : 'Yes, delete'}</button><button type="button" className={secondaryBtn} onClick={() => setState('idle')}>{id ? 'Batal' : 'Cancel'}</button></span>;
  if (state === 'in_use') return <span className="text-xs text-[var(--egvox-text-secondary)]">{id ? `Dipakai ${refs} catatan; nonaktifkan saja.` : `Used by ${refs} records; deactivate instead.`} <button type="button" className="underline" onClick={() => setState('idle')}>OK</button></span>;
  return <button type="button" disabled={busy || state === 'checking'} className={secondaryBtn} onClick={() => void check()}>{state === 'checking' ? '…' : (id ? 'Hapus' : 'Delete')}</button>;
}

function EditLabels({ id, row, onSave, busy }: { id: boolean; row: { label_en: string; label_id: string }; onSave: (v: { label_en: string; label_id: string }) => void; busy: boolean }) {
  const [open, setOpen] = useState(false); const [v, setV] = useState({ label_en: row.label_en, label_id: row.label_id });
  if (!open) return <button type="button" className={secondaryBtn} onClick={() => { setV({ label_en: row.label_en, label_id: row.label_id }); setOpen(true); }}>{id ? 'Ubah' : 'Edit'}</button>;
  return <form className="flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); setOpen(false); onSave(v); }}>
    <label className="text-xs">EN<input className={input} value={v.label_en} onChange={(e) => setV({ ...v, label_en: e.target.value })} required minLength={2} maxLength={160} /></label>
    <label className="text-xs">ID<input className={input} value={v.label_id} onChange={(e) => setV({ ...v, label_id: e.target.value })} required minLength={2} maxLength={160} /></label>
    <button type="submit" disabled={busy} className={secondaryBtn}>{id ? 'Simpan' : 'Save'}</button><button type="button" className={secondaryBtn} onClick={() => setOpen(false)}>{id ? 'Batal' : 'Cancel'}</button>
  </form>;
}

function TaxonomyMaster({ id, onChange }: { id: boolean; onChange: () => Promise<void> }) {
  const [rows, setRows] = useState<TaxNode[] | null>(null); const [loadError, setLoadError] = useState(''); const [filter, setFilter] = useState('');
  const load = useCallback(async () => { try { setRows((await egvoxApi<{ items: TaxNode[] }>('/capture/taxonomy')).items); setLoadError(''); } catch (e) { setLoadError(errText(e)); } await onChange(); }, [onChange]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const { error, notice, busy, act } = useAction(load);
  const [form, setForm] = useState({ slug: '', parent_id: '', label_en: '', label_id: '', sensitive: false });
  const byId = useMemo(() => new Map((rows || []).map((r) => [r.id, r])), [rows]);
  const visible = useMemo(() => (rows || []).filter((r) => !filter || [r.slug, r.label_en, r.label_id].some((s) => s.toLowerCase().includes(filter.toLowerCase()))), [rows, filter]);
  const levelName = (l: number) => (l === 1 ? (id ? 'Kategori' : 'Category') : l === 2 ? (id ? 'Subkategori' : 'Subcategory') : (id ? 'Tugas' : 'Task'));
  return <section className={card}>
    <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">{id ? 'Taksonomi aktivitas' : 'Activity taxonomy'}</h3>
      <input className={`${input} max-w-xs`} placeholder={id ? 'Cari slug atau label' : 'Search slug or label'} aria-label={id ? 'Cari taksonomi' : 'Search taxonomy'} value={filter} onChange={(e) => setFilter(e.target.value)} /></div>
    <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Kategori sensitif dibuat nonaktif dan hanya bisa diaktifkan setelah review kebijakan/legal tercatat. Entri sensitif tidak pernah dihapus.' : 'Sensitive categories start inactive and can be activated only after a recorded policy/legal review. Sensitive entries are never deleted.'}</p>
    <Notice error={error || loadError} notice={notice} />
    {!rows && !loadError ? <LoadingBlock /> : <div className="mt-3 max-h-[480px] overflow-auto">
      {visible.length === 0 ? <p className="text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada entri.' : 'No entries yet.'}</p> :
      <table className="w-full text-sm"><thead className="sticky top-0 bg-[var(--egvox-bg-surface)] text-left text-xs text-[var(--egvox-text-secondary)]"><tr><th className="py-2">{id ? 'Label' : 'Label'}</th><th>{id ? 'Tingkat' : 'Level'}</th><th>{id ? 'Induk' : 'Parent'}</th><th>Status</th><th className="text-right">{id ? 'Aksi' : 'Actions'}</th></tr></thead>
        <tbody>{visible.map((t) => <tr key={t.id} className="border-t border-[var(--egvox-border-default)] align-top">
          <td className="py-2"><p className="font-medium">{id ? t.label_id : t.label_en}</p><p className="text-xs text-[var(--egvox-text-secondary)]">{t.slug}{t.sensitive ? (id ? ' · sensitif' : ' · sensitive') : ''}</p></td>
          <td>{levelName(t.level)}</td><td className="text-xs">{t.parent_id ? (id ? byId.get(t.parent_id)?.label_id : byId.get(t.parent_id)?.label_en) || '—' : '—'}</td>
          <td><StatusPill value={t.status} /></td>
          <td><div className="flex flex-wrap justify-end gap-1">
            <EditLabels id={id} row={t} busy={busy} onSave={(v) => void act(() => egvoxApi('/admin/capture/taxonomy/' + t.id, json('PATCH', v)), id ? 'Label diperbarui.' : 'Labels updated.')} />
            {t.sensitive && !t.policy_reviewed_at && <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/capture/taxonomy/' + t.id, json('PATCH', { policy_reviewed: true })), id ? 'Review kebijakan tercatat.' : 'Policy review recorded.')}>{id ? 'Catat review kebijakan' : 'Record policy review'}</button>}
            <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/capture/taxonomy/' + t.id, json('PATCH', { status: t.status === 'active' ? 'inactive' : 'active' })), id ? 'Status diperbarui.' : 'Status updated.')}>{t.status === 'active' ? (id ? 'Nonaktifkan' : 'Deactivate') : (id ? 'Aktifkan' : 'Activate')}</button>
            {!t.sensitive && <DeleteButton id={id} kind="activity_taxonomy" entryKey={t.id} busy={busy} onDelete={() => void act(() => egvoxApi('/admin/capture/taxonomy/' + t.id, json('DELETE')), id ? 'Entri dihapus.' : 'Entry deleted.')} />}
          </div></td></tr>)}</tbody></table>}
    </div>}
    <form className="mt-4 grid gap-2 md:grid-cols-6" onSubmit={(e) => { e.preventDefault(); void act(() => egvoxApi('/admin/capture/taxonomy', json('POST', { ...form, parent_id: form.parent_id || null })), id ? 'Entri ditambahkan.' : 'Entry added.').then(() => setForm({ slug: '', parent_id: '', label_en: '', label_id: '', sensitive: false })); }}>
      <label className="text-xs">Slug<input className={input} value={form.slug} onChange={(e) => setForm({ ...form, slug: e.target.value })} pattern="[a-z0-9]+(-[a-z0-9]+)*" required /></label>
      <label className="text-xs">{id ? 'Induk' : 'Parent'}<select className={input} value={form.parent_id} onChange={(e) => setForm({ ...form, parent_id: e.target.value })}><option value="">{id ? '— (kategori)' : '— (category)'}</option>{(rows || []).filter((r) => r.level < 3).map((r) => <option key={r.id} value={r.id}>{'· '.repeat(r.level - 1)}{id ? r.label_id : r.label_en}</option>)}</select></label>
      <label className="text-xs">Label EN<input className={input} value={form.label_en} onChange={(e) => setForm({ ...form, label_en: e.target.value })} required minLength={2} /></label>
      <label className="text-xs">Label ID<input className={input} value={form.label_id} onChange={(e) => setForm({ ...form, label_id: e.target.value })} required minLength={2} /></label>
      <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={form.sensitive} onChange={(e) => setForm({ ...form, sensitive: e.target.checked })} />{id ? 'Sensitif' : 'Sensitive'}</label>
      <button type="submit" disabled={busy} className={primaryBtn}>{id ? 'Tambah' : 'Add'}</button>
    </form>
  </section>;
}

function ReasonMaster({ id, kind, onChange }: { id: boolean; kind: 'qa' | 'annotation'; onChange: () => Promise<void> }) {
  const listUrl = kind === 'qa' ? '/qa/reason-codes?include_inactive=true' : '/admin/annotation/reason-codes';
  const base = kind === 'qa' ? '/admin/qa/reason-codes' : '/admin/annotation/reason-codes';
  const decisionsAll = kind === 'qa' ? ['rework', 'rejected'] : ['revision_requested', 'rejected'];
  const decisionLabel = (d: string) => ({ rework: id ? 'Perbaikan' : 'Rework', revision_requested: id ? 'Revisi' : 'Revision', rejected: id ? 'Ditolak' : 'Rejected' } as Record<string, string>)[d] || d;
  const [rows, setRows] = useState<Reason[] | null>(null); const [loadError, setLoadError] = useState('');
  const load = useCallback(async () => { try { setRows((await egvoxApi<{ items: Reason[] }>(listUrl)).items); setLoadError(''); } catch (e) { setLoadError(errText(e)); } await onChange(); }, [listUrl, onChange]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const { error, notice, busy, act } = useAction(load);
  const empty = { code: '', layer: 'technical', label_en: '', label_id: '', decisions: [decisionsAll[0]] as string[] };
  const [form, setForm] = useState(empty);
  return <section className={card}>
    <h3 className="font-semibold">{kind === 'qa' ? (id ? 'Kode alasan QA' : 'QA reason codes') : (id ? 'Kode alasan anotasi' : 'Annotation reason codes')}</h3>
    <Notice error={error || loadError} notice={notice} />
    {!rows && !loadError ? <LoadingBlock /> : rows && rows.length === 0 ? <p className="mt-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada kode.' : 'No codes yet.'}</p> :
    <div className="mt-3 overflow-x-auto"><table className="w-full text-sm"><thead className="text-left text-xs text-[var(--egvox-text-secondary)]"><tr><th className="py-2">{id ? 'Kode' : 'Code'}</th><th>Label</th>{kind === 'qa' && <th>{id ? 'Lapisan' : 'Layer'}</th>}<th>{id ? 'Keputusan' : 'Decisions'}</th><th>Status</th><th className="text-right">{id ? 'Aksi' : 'Actions'}</th></tr></thead>
      <tbody>{(rows || []).map((c) => <tr key={c.code} className="border-t border-[var(--egvox-border-default)] align-top">
        <td className="py-2 font-mono text-xs">{c.code}</td><td>{id ? c.label_id : c.label_en}</td>{kind === 'qa' && <td className="text-xs">{c.layer}</td>}
        <td className="text-xs">{c.decisions.map(decisionLabel).join(', ')}</td><td><StatusPill value={c.status} /></td>
        <td><div className="flex flex-wrap justify-end gap-1">
          <EditLabels id={id} row={c} busy={busy} onSave={(v) => void act(() => egvoxApi(base + '/' + c.code, json('PATCH', v)), id ? 'Label diperbarui.' : 'Labels updated.')} />
          <button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi(base + '/' + c.code, json('PATCH', { status: c.status === 'active' ? 'inactive' : 'active' })), id ? 'Status diperbarui.' : 'Status updated.')}>{c.status === 'active' ? (id ? 'Nonaktifkan' : 'Deactivate') : (id ? 'Aktifkan' : 'Activate')}</button>
          <DeleteButton id={id} kind={kind === 'qa' ? 'qa_reason_code' : 'annotation_reason_code'} entryKey={c.code} busy={busy} onDelete={() => void act(() => egvoxApi(base + '/' + c.code, json('DELETE')), id ? 'Kode dihapus.' : 'Code deleted.')} />
        </div></td></tr>)}</tbody></table></div>}
    <form className="mt-4 grid gap-2 md:grid-cols-6" onSubmit={(e) => { e.preventDefault(); const body = kind === 'qa' ? form : { code: form.code, label_en: form.label_en, label_id: form.label_id, decisions: form.decisions };
      void act(() => egvoxApi(base, json('POST', body)), id ? 'Kode ditambahkan.' : 'Code added.').then(() => setForm(empty)); }}>
      <label className="text-xs">{id ? 'Kode' : 'Code'}<input className={input} value={form.code} onChange={(e) => setForm({ ...form, code: e.target.value })} pattern="[a-z0-9_]{3,60}" required /></label>
      {kind === 'qa' && <label className="text-xs">{id ? 'Lapisan' : 'Layer'}<select className={input} value={form.layer} onChange={(e) => setForm({ ...form, layer: e.target.value })}>{['technical', 'specification', 'content', 'privacy', 'metadata'].map((l) => <option key={l} value={l}>{l}</option>)}</select></label>}
      <label className="text-xs">Label EN<input className={input} value={form.label_en} onChange={(e) => setForm({ ...form, label_en: e.target.value })} required minLength={3} /></label>
      <label className="text-xs">Label ID<input className={input} value={form.label_id} onChange={(e) => setForm({ ...form, label_id: e.target.value })} required minLength={3} /></label>
      <fieldset className="text-xs"><legend>{id ? 'Keputusan' : 'Decisions'}</legend>{decisionsAll.map((d) => <label key={d} className="mr-2 inline-flex items-center gap-1"><input type="checkbox" checked={form.decisions.includes(d)} onChange={(e) => setForm({ ...form, decisions: e.target.checked ? [...form.decisions, d] : form.decisions.filter((x) => x !== d) })} />{decisionLabel(d)}</label>)}</fieldset>
      <button type="submit" disabled={busy || form.decisions.length === 0} className={primaryBtn}>{id ? 'Tambah' : 'Add'}</button>
    </form>
  </section>;
}

function ServiceTypeMaster({ id }: { id: boolean }) {
  const [rows, setRows] = useState<ServiceType[] | null>(null); const [loadError, setLoadError] = useState('');
  const load = useCallback(async () => { try { setRows((await egvoxApi<{ items: ServiceType[] }>('/annotation/service-types')).items); setLoadError(''); } catch (e) { setLoadError(errText(e)); } }, []);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const { error, notice, busy, act } = useAction(load);
  return <section className={card}>
    <h3 className="font-semibold">{id ? 'Jenis layanan anotasi' : 'Annotation service types'}</h3>
    <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Jenis layanan terikat pada alat anotasi yang tersedia. Hanya jenis yang memiliki alat di workspace yang dapat diaktifkan.' : 'Service types are tied to the annotation tools that exist. Only types with a workspace tool can be activated.'}</p>
    <Notice error={error || loadError} notice={notice} />
    {!rows && !loadError ? <LoadingBlock /> : <ul className="mt-3 divide-y divide-[var(--egvox-border-default)]">{(rows || []).map((t) => <li key={t.code} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
      <span><span className="font-medium">{id ? t.label_id : t.label_en}</span> <span className="text-xs text-[var(--egvox-text-secondary)]">{t.code} · {t.geometry}</span></span>
      <span className="flex items-center gap-2"><StatusPill value={t.active ? 'active' : 'inactive'} /><button type="button" disabled={busy} className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/annotation/service-types/' + t.code, json('PATCH', { active: !t.active })), id ? 'Jenis layanan diperbarui.' : 'Service type updated.')}>{t.active ? (id ? 'Nonaktifkan' : 'Deactivate') : (id ? 'Aktifkan' : 'Activate')}</button></span></li>)}</ul>}
  </section>;
}

function PayoutPolicyMaster({ id, locale, onChange }: { id: boolean; locale: string; onChange: () => Promise<void> }) {
  const [rows, setRows] = useState<Policy[] | null>(null); const [loadError, setLoadError] = useState('');
  const load = useCallback(async () => { try { setRows((await egvoxApi<{ items: Policy[] }>('/admin/payout-policies')).items); setLoadError(''); } catch (e) { setLoadError(errText(e)); } await onChange(); }, [onChange]);
  useEffect(() => { void Promise.resolve().then(load); }, [load]);
  const { error, notice, busy, act, setError } = useAction(load);
  const [edit, setEdit] = useState<Record<string, { min: string; threshold: string; hours: string }>>({});
  return <section className={card}>
    <h3 className="font-semibold">{id ? 'Kebijakan payout per region' : 'Payout policy per region'}</h3>
    <p className="mt-1 text-xs text-[var(--egvox-text-secondary)]">{id ? 'Nilai minimum, ambang persetujuan ganda, dan masa tunggu perubahan rekening adalah keputusan bisnis; tidak ada nilai bawaan. Tanpa kebijakan, setiap payout memerlukan dua penyetuju keuangan.' : 'Minimum amount, dual-approval threshold and destination cooling-off are business decisions; there are no defaults. Without a policy every payout needs two finance approvers.'}</p>
    <Notice error={error || loadError} notice={notice} />
    {!rows && !loadError ? <LoadingBlock /> : <div className="mt-3 grid gap-3 md:grid-cols-2">{(rows || []).map((p) => { const e = edit[p.region]; return <div key={p.region} className="rounded-xl border border-[var(--egvox-border-default)] p-4">
      <p className="font-semibold">{p.region === 'indonesia' ? 'Indonesia (IDR)' : `${id ? 'Internasional' : 'International'} (${p.currency})`}</p>
      {p.policy ? <dl className="mt-2 grid grid-cols-2 gap-1 text-sm"><dt className="text-[var(--egvox-text-secondary)]">{id ? 'Minimum' : 'Minimum'}</dt><dd className="text-right tabular-nums">{formatMinor(p.policy.min_amount_minor, p.currency, locale)}</dd>
        <dt className="text-[var(--egvox-text-secondary)]">{id ? 'Ambang 2 penyetuju' : 'Two-approver threshold'}</dt><dd className="text-right tabular-nums">{formatMinor(p.policy.dual_control_threshold_minor, p.currency, locale)}</dd>
        <dt className="text-[var(--egvox-text-secondary)]">{id ? 'Masa tunggu rekening' : 'Destination cooling-off'}</dt><dd className="text-right tabular-nums">{p.policy.destination_cooling_off_hours} {id ? 'jam' : 'h'}</dd></dl>
        : <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum dikonfigurasi.' : 'Not configured.'}</p>}
      {!e ? <button type="button" className={`${secondaryBtn} mt-3`} onClick={() => setEdit({ ...edit, [p.region]: { min: '', threshold: '', hours: p.policy ? String(p.policy.destination_cooling_off_hours) : '' } })}>{p.policy ? (id ? 'Ubah' : 'Edit') : (id ? 'Konfigurasi' : 'Configure')}</button> :
      <form className="mt-3 grid gap-2" onSubmit={(ev) => { ev.preventDefault(); const min = toMinor(e.min, p.currency); const thr = toMinor(e.threshold, p.currency); const hours = Number(e.hours);
        if (!min || !thr || !Number.isInteger(hours) || hours < 0 || hours > 720) { setError(id ? 'Isi nilai yang valid (masa tunggu 0–720 jam).' : 'Enter valid values (cooling-off 0–720 hours).'); return; }
        void act(() => egvoxApi('/admin/payout-policies/' + p.region, json('PUT', { min_amount_minor: min, dual_control_threshold_minor: thr, destination_cooling_off_hours: hours })), id ? 'Kebijakan payout disimpan.' : 'Payout policy saved.').then(() => setEdit({ ...edit, [p.region]: undefined as never })); }}>
        <label className="text-xs">{id ? `Minimum (${p.currency})` : `Minimum (${p.currency})`}<input className={input} inputMode="decimal" value={e.min} onChange={(x) => setEdit({ ...edit, [p.region]: { ...e, min: x.target.value } })} required /></label>
        <label className="text-xs">{id ? `Ambang 2 penyetuju (${p.currency})` : `Two-approver threshold (${p.currency})`}<input className={input} inputMode="decimal" value={e.threshold} onChange={(x) => setEdit({ ...edit, [p.region]: { ...e, threshold: x.target.value } })} required /></label>
        <label className="text-xs">{id ? 'Masa tunggu rekening (jam)' : 'Destination cooling-off (hours)'}<input className={input} inputMode="numeric" value={e.hours} onChange={(x) => setEdit({ ...edit, [p.region]: { ...e, hours: x.target.value } })} required /></label>
        <div className="flex gap-2"><button type="submit" disabled={busy} className={primaryBtn}>{id ? 'Simpan' : 'Save'}</button><button type="button" className={secondaryBtn} onClick={() => setEdit({ ...edit, [p.region]: undefined as never })}>{id ? 'Batal' : 'Cancel'}</button></div>
      </form>}
    </div>; })}</div>}
  </section>;
}
