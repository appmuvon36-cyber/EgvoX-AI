'use client';
// Phase 10 — Capture specification & collection operations (Master PRD §5, Phase 10). All data comes from FastAPI:
// field catalog, taxonomy, templates, versioned specifications/SOPs, Work Order binding, contributor acknowledgement,
// capture sessions, submission tracking and collection dashboards. Nothing here is simulated.
import React, { useCallback, useEffect, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { activeVendorOrg } from './RecruitmentViews';
import { card, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

type Field = { key: string; label_en: string; label_id: string; kind: 'enum' | 'enum_multi' | 'text' | 'number'; allowed: string[] };
type FieldValue = { requirement: 'required' | 'optional' | 'not_applicable'; value: unknown };
type Fields = Record<string, FieldValue>;
type TaxNode = { id: string; parent_id: string | null; slug: string; level: number; label_en: string; label_id: string; sensitive: boolean; status: string; policy_reviewed_at: string | null };
type Template = { id: string; slug: string; name: string; status: string; current_version: number; version_id: string | null; fields: Fields | null };
type SpecVersion = { id: string; version: number; fields_sha256: string; change_note: string; created_at: string };
type SopVersion = { id: string; version: number; title: string; created_at: string };
type Spec = { id: string; title: string; taxonomy_node_id: string | null; draft_fields: Fields; current_version: number; status: string; versions: SpecVersion[]; sop_versions: SopVersion[] };
type Project = { id: string; title: string; status: string };

const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const valueText = (v: unknown) => (Array.isArray(v) ? v.join(', ') : v === null || v === undefined || v === '' ? '—' : String(v));
const duration = (ms: number) => `${Math.floor(ms / 3600000)}h ${Math.floor((ms % 3600000) / 60000)}m`;

function useCatalog() {
  const [fields, setFields] = useState<Field[]>([]); const [taxonomy, setTaxonomy] = useState<TaxNode[]>([]);
  useEffect(() => { let active = true; void Promise.all([egvoxApi<{ items: Field[] }>('/capture/fields'), egvoxApi<{ items: TaxNode[] }>('/capture/taxonomy')])
    .then(([f, t]) => { if (active) { setFields(f.items || []); setTaxonomy(t.items || []); } }).catch(() => undefined); return () => { active = false; }; }, []);
  return { fields, taxonomy };
}

const taxLabel = (taxonomy: TaxNode[], id: string | null, idLocale: boolean) => {
  const chain: string[] = []; let node = taxonomy.find((t) => t.id === id);
  while (node) { chain.unshift(idLocale ? node.label_id : node.label_en); node = taxonomy.find((t) => t.id === node?.parent_id); }
  return chain.join(' › ') || '—';
};

export const SpecFieldsTable: React.FC<{ fields: Field[]; values: Fields; locale: string; onChange?: (next: Fields) => void }> = ({ fields, values, locale, onChange }) => {
  const id = locale === 'id';
  const set = (key: string, patch: Partial<FieldValue>) => onChange?.({ ...values, [key]: { requirement: values[key]?.requirement || 'optional', value: values[key]?.value ?? null, ...patch } });
  const shown = onChange ? fields : fields.filter((f) => values[f.key] && values[f.key].requirement !== 'not_applicable');
  return <div className="overflow-x-auto"><table className="w-full text-left text-xs"><thead><tr className="text-[var(--egvox-text-muted)]"><th className="py-1 pr-2">{id ? 'Field' : 'Field'}</th><th className="py-1 pr-2">{id ? 'Status' : 'Requirement'}</th><th className="py-1">{id ? 'Nilai' : 'Value'}</th></tr></thead>
    <tbody>{shown.map((f) => { const v = values[f.key]; return <tr key={f.key} className="border-t border-[var(--egvox-border-default)] align-top">
      <td className="py-2 pr-2 font-semibold">{id ? f.label_id : f.label_en}</td>
      <td className="py-2 pr-2">{onChange ? <select value={v?.requirement || ''} onChange={(e) => e.target.value ? set(f.key, { requirement: e.target.value as FieldValue['requirement'] }) : onChange(Object.fromEntries(Object.entries(values).filter(([k]) => k !== f.key)))} className={input + ' mt-0'}>
        <option value="">{id ? '(tidak dipakai)' : '(not used)'}</option><option value="required">{id ? 'wajib' : 'required'}</option><option value="optional">{id ? 'opsional' : 'optional'}</option><option value="not_applicable">{id ? 'tidak berlaku' : 'not applicable'}</option></select> : <StatusPill value={v?.requirement || ''} />}</td>
      <td className="py-2">{!onChange ? valueText(v?.value) : !v || v.requirement === 'not_applicable' ? <span className="text-[var(--egvox-text-muted)]">—</span>
        : f.kind === 'enum' ? <select value={String(v.value ?? '')} onChange={(e) => set(f.key, { value: e.target.value || null })} className={input + ' mt-0'}><option value="">—</option>{f.allowed.map((a) => <option key={a}>{a}</option>)}</select>
        : f.kind === 'enum_multi' ? <div className="flex flex-wrap gap-2">{f.allowed.map((a) => { const list = Array.isArray(v.value) ? v.value as string[] : []; return <label key={a} className="inline-flex items-center gap-1"><input type="checkbox" checked={list.includes(a)} onChange={(e) => set(f.key, { value: e.target.checked ? [...list, a] : list.filter((x) => x !== a) })} />{a}</label>; })}</div>
        : f.kind === 'number' ? <input type="number" min={0} value={v.value === null || v.value === undefined ? '' : String(v.value)} onChange={(e) => set(f.key, { value: e.target.value === '' ? null : Number(e.target.value) })} className={input + ' mt-0'} />
        : <textarea value={String(v.value ?? '')} maxLength={2000} onChange={(e) => set(f.key, { value: e.target.value })} className={input + ' mt-0 min-h-10'} />}</td></tr>; })}</tbody></table>
    {!shown.length && <p className="py-2 text-xs text-[var(--egvox-text-muted)]">{id ? 'Belum ada field.' : 'No fields.'}</p>}</div>;
};

// ------------------------------------------------------------------------------------------- vendor: specifications
export const VendorCaptureSpecsView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id'; const { fields, taxonomy } = useCatalog();
  const [org, setOrg] = useState<{ id: string } | null>(null); const [projects, setProjects] = useState<Project[]>([]); const [projectId, setProjectId] = useState('');
  const [specs, setSpecs] = useState<Spec[] | null>(null); const [templates, setTemplates] = useState<Template[]>([]);
  const [editing, setEditing] = useState<Spec | null>(null); const [draft, setDraft] = useState<Fields>({});
  const [form, setForm] = useState({ title: '', taxonomy: '', template: '' }); const [sop, setSop] = useState({ title: '', body: '' }); const [note, setNote] = useState('');
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const v = await activeVendorOrg(); if (!active || !v) { setSpecs([]); return; } setOrg(v);
    const [p, t] = await Promise.all([egvoxApi<{ items: Project[] }>('/vendor/projects?organization_id=' + v.id), egvoxApi<{ items: Template[] }>('/capture/templates')]);
    if (!active) return; setProjects(p.items || []); setTemplates((t.items || []).filter((x) => x.status === 'active')); setProjectId((p.items || [])[0]?.id || ''); if (!(p.items || []).length) setSpecs([]);
  } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat proyek':'Unable to load projects'))); } })(); return () => { active = false; }; }, [id]);
  const load = useCallback(async (pid: string) => (await egvoxApi<{ items: Spec[] }>('/vendor/projects/' + pid + '/capture-specs')).items || [], []);
  useEffect(() => { if (!projectId) return; let active = true; void load(projectId).then((r) => { if (active) setSpecs(r); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat spesifikasi':'Unable to load specifications'))); }); return () => { active = false; }; }, [id, projectId, load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); const next = await load(projectId); setSpecs(next); if (editing) { const e = next.find((s) => s.id === editing.id) || null; setEditing(e); if (e) setDraft(e.draft_fields); } } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  if (!org && specs === null && !error) return <LoadingBlock />;
  return <div className="space-y-5">
    <section className={card}><h2 className="font-bold">{id ? 'Spesifikasi capture' : 'Capture specifications'}</h2>
      <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Setiap publikasi membuat versi immutable. Work Order merujuk versi persis, dan kontributor wajib mengakui versi tersebut sebelum capture dan upload.' : 'Each publish creates an immutable version. Work Orders reference an exact version, and contributors must acknowledge it before capture and upload.'}</p>
      <label className="mt-3 block text-xs font-semibold">{id ? 'Proyek' : 'Project'}<select value={projectId} onChange={(e) => { setSpecs(null); setEditing(null); setProjectId(e.target.value); }} className={input}>{projects.map((p) => <option key={p.id} value={p.id}>{p.title} · {p.status}</option>)}</select></label>
      {!projects.length && <p className="mt-2 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Buat proyek terlebih dahulu.' : 'Create a project first.'}</p>}</section>
    <Notice error={error} notice={notice} />
    {projectId && specs === null ? <LoadingBlock /> : projectId && <>
      <section className={card}><div className="divide-y divide-[var(--egvox-border-default)]">{(specs || []).map((s) => <div key={s.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
        <span><span className="font-semibold">{s.title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{taxLabel(taxonomy, s.taxonomy_node_id, id)} · v{s.current_version} · {s.sop_versions.length} SOP</span></span>
        <span className="flex items-center gap-2"><StatusPill value={s.status} /><button type="button" className={secondaryBtn} onClick={() => { setEditing(s); setDraft(s.draft_fields); }}>{id ? 'Kelola' : 'Manage'}</button></span></div>)}</div>
        {!(specs || []).length && <p className="text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada spesifikasi untuk proyek ini.' : 'No specifications for this project yet.'}</p>}
        <form className="mt-4 grid gap-3 md:grid-cols-3" onSubmit={(e) => { e.preventDefault(); void act(() => egvoxApi('/vendor/projects/' + projectId + '/capture-specs', { method: 'POST', body: JSON.stringify({ title: form.title, taxonomy_node_id: form.taxonomy || null, template_version_id: form.template || null, import_project_specification: true }) }), id ? 'Draft dibuat dari template dan spesifikasi proyek.' : 'Draft created from the template and project specification.'); }}>
          <label className="text-xs font-semibold">{id ? 'Judul' : 'Title'}<input required minLength={3} value={form.title} onChange={(e) => setForm({ ...form, title: e.target.value })} className={input} /></label>
          <label className="text-xs font-semibold">{id ? 'Kategori' : 'Category'}<select value={form.taxonomy} onChange={(e) => setForm({ ...form, taxonomy: e.target.value })} className={input}><option value="">—</option>{taxonomy.filter((t) => t.status === 'active').map((t) => <option key={t.id} value={t.id}>{'— '.repeat(t.level - 1)}{id ? t.label_id : t.label_en}</option>)}</select></label>
          <label className="text-xs font-semibold">Template<select value={form.template} onChange={(e) => setForm({ ...form, template: e.target.value })} className={input}><option value="">{id ? '(tanpa template)' : '(no template)'}</option>{templates.filter((t) => t.version_id).map((t) => <option key={t.id} value={t.version_id || ''}>{t.name} v{t.current_version}</option>)}</select></label>
          <div><button className={primaryBtn}>{id ? 'Buat draft' : 'Create draft'}</button></div></form></section>
      {editing && <section className={card + ' space-y-4'}><h3 className="font-bold">{editing.title} · {id ? 'draft' : 'draft'}</h3>
        <SpecFieldsTable fields={fields} values={draft} locale={locale} onChange={setDraft} />
        <div className="flex flex-wrap items-end gap-2"><button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/vendor/capture-specs/' + editing.id + '/draft', { method: 'PUT', body: JSON.stringify({ fields: draft }) }), id ? 'Draft disimpan.' : 'Draft saved.')}>{id ? 'Simpan draft' : 'Save draft'}</button>
          <label className="text-xs font-semibold">{id ? 'Catatan perubahan' : 'Change note'}<input value={note} maxLength={1000} onChange={(e) => setNote(e.target.value)} className={input} /></label>
          <button type="button" className={primaryBtn} onClick={() => void act(async () => { await egvoxApi('/vendor/capture-specs/' + editing.id + '/draft', { method: 'PUT', body: JSON.stringify({ fields: draft }) }); await egvoxApi('/vendor/capture-specs/' + editing.id + '/publish', { method: 'POST', body: JSON.stringify({ change_note: note }) }); setNote(''); }, id ? 'Versi baru dipublikasikan.' : 'New version published.')}>{id ? 'Publikasikan versi' : 'Publish version'}</button></div>
        <div><h4 className="text-sm font-semibold">{id ? 'Versi terpublikasi' : 'Published versions'}</h4>{editing.versions.map((v) => <p key={v.id} className="text-xs">v{v.version} · {new Date(v.created_at).toLocaleString()} · <span className="font-mono">{v.fields_sha256.slice(0, 12)}</span>{v.change_note ? ' · ' + v.change_note : ''}</p>)}{!editing.versions.length && <p className="text-xs text-[var(--egvox-text-muted)]">—</p>}</div>
        <form className="grid gap-2" onSubmit={(e) => { e.preventDefault(); void act(async () => { await egvoxApi('/vendor/capture-specs/' + editing.id + '/sop-versions', { method: 'POST', body: JSON.stringify(sop) }); setSop({ title: '', body: '' }); }, id ? 'Versi SOP dibuat.' : 'SOP version created.'); }}>
          <h4 className="text-sm font-semibold">{id ? 'SOP berversi' : 'Versioned SOP'} ({editing.sop_versions.map((s) => 'v' + s.version).join(', ') || '—'})</h4>
          <input required minLength={3} placeholder={id ? 'Judul SOP' : 'SOP title'} value={sop.title} onChange={(e) => setSop({ ...sop, title: e.target.value })} className={input} />
          <textarea required minLength={20} maxLength={50000} placeholder={id ? 'Instruksi capture langkah demi langkah' : 'Step-by-step capture instructions'} value={sop.body} onChange={(e) => setSop({ ...sop, body: e.target.value })} className={input + ' min-h-28'} />
          <div><button className={secondaryBtn}>{id ? 'Simpan sebagai versi SOP baru' : 'Save as new SOP version'}</button></div></form>
      </section>}
    </>}
  </div>;
};

// ------------------------------------------------------------------------------------------- Work Order section
type Session = { id: string; title: string; status: string; planned_start: string | null; location_country: string | null; location_city: string | null; camera_mounting: string | null; media_count: number; binding_version: number };
type Binding = { binding_version: number; spec_version_id: string; spec_version: number; spec_title: string; fields: Fields; fields_sha256: string; sop_version_id: string | null; sop_version: number | null; sop_title: string | null; sop_body: string | null };
type CaptureState = { viewer_role: 'contributor' | 'organization' | 'operations'; binding: Binding | null; acknowledged: boolean; acknowledged_at: string | null; statement: string | null; sessions: Session[];
  available_spec_versions: { version_id: string; version: number; specification_id: string; title: string; sop_versions: SopVersion[] }[]; work_order: { status: string } };
type Summary = { submitted_files: number; by_status: Record<string, number>; validated_duration_ms: number };

export const WorkOrderCaptureSection: React.FC<{ workOrderId: string }> = ({ workOrderId }) => {
  const { locale } = useAppState(); const id = locale === 'id'; const { fields } = useCatalog();
  const [c, setC] = useState<CaptureState | null>(null); const [summary, setSummary] = useState<Summary | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const [bind, setBind] = useState({ spec: '', sop: '', change: '' }); const [sops, setSops] = useState<SopVersion[]>([]);
  const [session, setSession] = useState({ title: '', planned_start: '', location_country: '', location_city: '', camera_mounting: '' });
  const load = useCallback(async () => { const [cap, sub] = await Promise.all([egvoxApi<CaptureState>('/work-orders/' + workOrderId + '/capture'), egvoxApi<{ summary: Summary }>('/work-orders/' + workOrderId + '/submissions')]); return { cap, sub: sub.summary }; }, [workOrderId]);
  useEffect(() => { let active = true; void load().then(({ cap, sub }) => { if (active) { setC(cap); setSummary(sub); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat data capture':'Unable to load capture data'))); }); return () => { active = false; }; }, [id, load]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); const r = await load(); setC(r.cap); setSummary(r.sub); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  const pickSpec = (versionId: string) => { setBind({ ...bind, spec: versionId, sop: '' }); setSops(c?.available_spec_versions.find((x) => x.version_id === versionId)?.sop_versions || []); };
  if (!c) return <section className={card}><h2 className="font-bold">{id ? 'Spesifikasi capture' : 'Capture specification'}</h2>{error ? <Notice error={error} /> : <LoadingBlock />}</section>;
  const contributor = c.viewer_role === 'contributor'; const b = c.binding;
  return <section className={card + ' space-y-4'}>
    <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-bold">{id ? 'Spesifikasi capture & sesi' : 'Capture specification & sessions'}</h2>{b && <StatusPill value={c.acknowledged ? (id ? 'diakui' : 'acknowledged') : (id ? 'menunggu pengakuan' : 'awaiting acknowledgement')} />}</div>
    <Notice error={error} notice={notice} />
    {b ? <div className="space-y-3"><p className="text-sm">{b.spec_title} · <strong>v{b.spec_version}</strong>{b.sop_version ? ` · SOP v${b.sop_version}` : ''} · {id ? 'binding' : 'binding'} #{b.binding_version}</p>
      <SpecFieldsTable fields={fields} values={b.fields} locale={locale} />
      {b.sop_body && <details className="rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-sm"><summary className="cursor-pointer font-semibold">{b.sop_title}</summary><p className="mt-2 whitespace-pre-wrap">{b.sop_body}</p></details>}
      {contributor && !c.acknowledged && c.statement && <div className="rounded-xl border border-amber-300 bg-amber-50 p-3 text-sm text-amber-900"><p>{c.statement}</p>
        <button type="button" className={primaryBtn + ' mt-2'} onClick={() => void act(() => egvoxApi('/work-orders/' + workOrderId + '/capture-acknowledgement', { method: 'POST', body: JSON.stringify({ binding_version: b.binding_version, accept_statement: true }) }), id ? 'Spesifikasi diakui. Anda dapat merencanakan sesi dan mengunggah.' : 'Specification acknowledged. You can plan sessions and upload.')}>{id ? 'Saya mengakui versi ini' : 'I acknowledge this version'}</button></div>}
      {c.acknowledged && c.acknowledged_at && <p className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Diakui pada ' : 'Acknowledged on '}{new Date(c.acknowledged_at).toLocaleString()}</p>}
    </div> : <p className="text-sm text-[var(--egvox-text-secondary)]">{contributor ? (id ? 'Perekrut belum menetapkan spesifikasi capture. Capture dan upload dibuka setelah spesifikasi ditetapkan dan Anda mengakuinya.' : 'The recruiter has not bound a capture specification yet. Capture and upload open once it is bound and you acknowledge it.') : (id ? 'Tetapkan versi spesifikasi capture untuk Work Order ini.' : 'Bind a capture specification version to this Work Order.')}</p>}
    {c.viewer_role === 'organization' && c.work_order.status !== 'canceled' && <form className="grid gap-3 md:grid-cols-3" onSubmit={(e) => { e.preventDefault(); void act(() => egvoxApi('/work-orders/' + workOrderId + '/capture-binding', { method: 'POST', body: JSON.stringify({ spec_version_id: bind.spec, sop_version_id: bind.sop || null, change_request_id: bind.change || null }) }), id ? 'Spesifikasi ditetapkan; kontributor diberi notifikasi.' : 'Specification bound; the contributor was notified.'); }}>
      <label className="text-xs font-semibold">{id ? 'Versi spesifikasi' : 'Specification version'}<select required value={bind.spec} onChange={(e) => pickSpec(e.target.value)} className={input}><option value="">—</option>{c.available_spec_versions.map((v) => <option key={v.version_id} value={v.version_id}>{v.title} v{v.version}</option>)}</select></label>
      <label className="text-xs font-semibold">SOP<select value={bind.sop} onChange={(e) => setBind({ ...bind, sop: e.target.value })} className={input}><option value="">—</option>{sops.map((s) => <option key={s.id} value={s.id}>{s.title} v{s.version}</option>)}</select></label>
      {b && <label className="text-xs font-semibold">{id ? 'Change Request diterima (wajib untuk mengganti)' : 'Accepted Change Request (required to change)'}<input required pattern="[0-9a-f-]{36}" value={bind.change} onChange={(e) => setBind({ ...bind, change: e.target.value })} className={input} /></label>}
      <div className="flex items-end"><button disabled={!bind.spec} className={primaryBtn}>{b ? (id ? 'Ganti versi' : 'Change version') : (id ? 'Tetapkan' : 'Bind')}</button></div>
      {!c.available_spec_versions.length && <p className="text-xs text-[var(--egvox-text-muted)] md:col-span-3">{id ? 'Publikasikan spesifikasi capture untuk proyek ini terlebih dahulu (tab Produksi).' : 'Publish a capture specification for this project first (Production tab).'}</p>}
    </form>}
    <div><h3 className="text-sm font-semibold">{id ? 'Sesi capture' : 'Capture sessions'}</h3>
      <div className="mt-1 divide-y divide-[var(--egvox-border-default)]">{c.sessions.map((s) => <div key={s.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
        <span><span className="font-semibold">{s.title}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{[s.location_city, s.location_country].filter(Boolean).join(', ') || '—'}{s.camera_mounting ? ' · ' + s.camera_mounting : ''} · {s.media_count} {id ? 'file' : 'files'}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={s.status} />
          {contributor && s.status === 'planned' && <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/capture-sessions/' + s.id + '/status', { method: 'POST', body: JSON.stringify({ status: 'in_progress' }) }), id ? 'Sesi dimulai.' : 'Session started.')}>{id ? 'Mulai' : 'Start'}</button>}
          {contributor && s.status === 'in_progress' && <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/capture-sessions/' + s.id + '/status', { method: 'POST', body: JSON.stringify({ status: 'completed' }) }), id ? 'Sesi selesai.' : 'Session completed.')}>{id ? 'Selesai' : 'Complete'}</button>}
          {contributor && ['planned', 'in_progress'].includes(s.status) && <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/capture-sessions/' + s.id + '/status', { method: 'POST', body: JSON.stringify({ status: 'canceled' }) }), id ? 'Sesi dibatalkan.' : 'Session canceled.')}>{id ? 'Batal' : 'Cancel'}</button>}</span></div>)}</div>
      {!c.sessions.length && <p className="text-xs text-[var(--egvox-text-muted)]">{id ? 'Belum ada sesi.' : 'No sessions yet.'}</p>}
      {contributor && c.acknowledged && <form className="mt-3 grid gap-2 md:grid-cols-5" onSubmit={(e) => { e.preventDefault(); void act(async () => { await egvoxApi('/work-orders/' + workOrderId + '/capture-sessions', { method: 'POST', body: JSON.stringify({ title: session.title, planned_start: session.planned_start ? new Date(session.planned_start).toISOString() : null, location_country: session.location_country || null, location_city: session.location_city || null, camera_mounting: session.camera_mounting || null }) }); setSession({ title: '', planned_start: '', location_country: '', location_city: '', camera_mounting: '' }); }, id ? 'Sesi direncanakan.' : 'Session planned.'); }}>
        <input required minLength={3} placeholder={id ? 'Judul sesi' : 'Session title'} value={session.title} onChange={(e) => setSession({ ...session, title: e.target.value })} className={input} />
        <input type="datetime-local" value={session.planned_start} onChange={(e) => setSession({ ...session, planned_start: e.target.value })} className={input} />
        <input placeholder={id ? 'Kota (opsional)' : 'City (optional)'} value={session.location_city} onChange={(e) => setSession({ ...session, location_city: e.target.value })} className={input} />
        <input placeholder="ID / US" maxLength={2} value={session.location_country} onChange={(e) => setSession({ ...session, location_country: e.target.value.toUpperCase() })} className={input} />
        <div className="flex gap-2"><select value={session.camera_mounting} onChange={(e) => setSession({ ...session, camera_mounting: e.target.value })} className={input}><option value="">{id ? 'Mounting' : 'Mounting'}</option>{['head', 'chest', 'glasses', 'handheld', 'other'].map((m) => <option key={m}>{m}</option>)}</select><button className={primaryBtn + ' mt-1'}>{id ? 'Rencanakan' : 'Plan'}</button></div>
        <p className="text-[11px] text-[var(--egvox-text-muted)] md:col-span-5">{id ? 'Hanya lokasi kasar (kota/negara) yang disimpan; tidak ada koordinat GPS.' : 'Only coarse location (city/country) is stored; no GPS coordinates.'}</p></form>}
    </div>
    {summary && <div className="rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs"><p className="font-semibold">{id ? 'Pelacakan submission' : 'Submission tracking'}: {summary.submitted_files} {id ? 'file' : 'files'} · {duration(summary.validated_duration_ms)}</p>
      <p className="mt-1 text-[var(--egvox-text-muted)]">{Object.entries(summary.by_status).filter(([, n]) => n > 0).map(([k, n]) => `${k.replaceAll('_', ' ')} ${n}`).join(' · ') || (id ? 'Belum ada submission.' : 'No submissions yet.')}</p></div>}
  </section>;
};

// ------------------------------------------------------------------------------------------- dashboards
type DashWO = { id: string; code: string; status: string; project_title: string; target_quantity?: number | null; quantity_unit?: string | null; binding_version: number | null; acknowledged: boolean; sessions?: number; open_sessions?: number; summary: Summary };
const DashRows: React.FC<{ items: DashWO[]; locale: string; contributor?: boolean }> = ({ items, locale, contributor }) => { const id = locale === 'id';
  return <div className="divide-y divide-[var(--egvox-border-default)]">{items.map((w) => <a key={w.id} href={'/work-orders/' + w.id + '#capture'} className="grid gap-1 py-3 text-sm md:grid-cols-[1.5fr_1fr_2fr]">
    <span><span className="font-semibold">{w.code}</span><span className="block text-xs text-[var(--egvox-text-muted)]">{w.project_title}</span></span>
    <span className="text-xs">{w.binding_version ? `${id ? 'Spesifikasi' : 'Spec'} #${w.binding_version} · ${w.acknowledged ? (id ? 'diakui' : 'acknowledged') : (id ? 'belum diakui' : 'not acknowledged')}` : (id ? 'Belum ada spesifikasi' : 'No specification bound')}<span className="block text-[var(--egvox-text-muted)]">{contributor ? `${w.open_sessions ?? 0} ${id ? 'sesi terbuka' : 'open sessions'}` : `${w.sessions ?? 0} ${id ? 'sesi' : 'sessions'}`}</span></span>
    <span className="text-xs">{w.summary.submitted_files} {id ? 'file' : 'files'}{w.target_quantity ? ` / target ${w.target_quantity} ${w.quantity_unit || ''}` : ''} · {duration(w.summary.validated_duration_ms)}<span className="block text-[var(--egvox-text-muted)]">{Object.entries(w.summary.by_status).filter(([, n]) => n > 0).map(([k, n]) => `${k.replaceAll('_', ' ')} ${n}`).join(' · ') || '—'}</span></span></a>)}
    {!items.length && <p className="py-3 text-sm text-[var(--egvox-text-secondary)]">{id ? 'Belum ada Work Order.' : 'No Work Orders yet.'}</p>}</div>; };

export const VendorCollectionDashboard: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [data, setData] = useState<{ work_orders: DashWO[]; totals: Summary; note: string } | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try { const v = await activeVendorOrg(); if (!v) { if (active) setData({ work_orders: [], totals: { submitted_files: 0, by_status: {}, validated_duration_ms: 0 }, note: '' }); return; }
    const r = await egvoxApi<{ work_orders: DashWO[]; totals: Summary; note: string }>('/vendor/organizations/' + v.id + '/collection-dashboard'); if (active) setData(r); } catch (e) { if (active) setError(errorText(e, (id?'Tidak dapat memuat dasbor':'Unable to load dashboard'))); } })(); return () => { active = false; }; }, [id]);
  return <section className={card}><h2 className="font-bold">{id ? 'Dashboard koleksi' : 'Collection dashboard'}</h2><Notice error={error} />
    {!data ? (!error && <LoadingBlock />) : <><div className="mt-3 grid gap-3 sm:grid-cols-4">{[[id ? 'File disubmit' : 'Files submitted', String(data.totals.submitted_files)], [id ? 'Menunggu QA' : 'Awaiting QA', String(data.totals.by_status.human_review || 0)], [id ? 'Karantina' : 'Quarantined', String((data.totals.by_status.quarantined || 0) + (data.totals.by_status.technical_validation || 0))], [id ? 'Durasi tervalidasi' : 'Validated duration', duration(data.totals.validated_duration_ms)]].map(([l, v]) =>
      <div key={l} className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-xs text-[var(--egvox-text-muted)]">{l}</p><p className="mt-1 text-lg font-bold tabular-nums">{v}</p></div>)}</div>
      <div className="mt-3"><DashRows items={data.work_orders} locale={locale} /></div><p className="mt-2 text-[11px] text-[var(--egvox-text-muted)]">{data.note}</p></>}</section>;
};

export const FreelancerCollectionView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [items, setItems] = useState<DashWO[] | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void egvoxApi<{ work_orders: DashWO[] }>('/freelancer/collection-dashboard').then((r) => { if (active) setItems(r.work_orders || []); }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat status koleksi':'Unable to load collection status'))); }); return () => { active = false; }; }, [id]);
  return <section className={card}><h2 className="font-bold">{id ? 'Status koleksi saya' : 'My collection status'}</h2>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Akui spesifikasi, rencanakan sesi capture, unggah video, dan pantau status review.' : 'Acknowledge the specification, plan capture sessions, upload video and track review status.'}</p>
    <Notice error={error} />{items === null ? (!error && <LoadingBlock />) : <DashRows items={items} locale={locale} contributor />}</section>;
};

// ------------------------------------------------------------------------------------------- operations/admin
export const AdminCaptureView: React.FC = () => {
  const { locale } = useAppState(); const id = locale === 'id';
  const { fields, taxonomy: initialTax } = useCatalog();
  const [taxonomy, setTaxonomy] = useState<TaxNode[]>([]); const [templates, setTemplates] = useState<Template[]>([]); const [overview, setOverview] = useState<Record<string, number> | null>(null);
  const [node, setNode] = useState({ slug: '', parent_id: '', label_en: '', label_id: '', sensitive: false }); const [tpl, setTpl] = useState({ slug: '', name: '', description: '' }); const [tplFields, setTplFields] = useState<Fields>({});
  const [error, setError] = useState(''); const [notice, setNotice] = useState('');
  const fetchAll = useCallback(async () => { const [t, tp, o] = await Promise.all([egvoxApi<{ items: TaxNode[] }>('/capture/taxonomy'), egvoxApi<{ items: Template[] }>('/capture/templates'), egvoxApi<Record<string, number>>('/admin/capture/overview')]); return { t: t.items || [], tp: tp.items || [], o }; }, []);
  const apply = (d: Awaited<ReturnType<typeof fetchAll>>) => { setTaxonomy(d.t); setTemplates(d.tp); setOverview(d.o); };
  useEffect(() => { let active = true; void fetchAll().then((d) => { if (active) { setTaxonomy(d.t); setTemplates(d.tp); setOverview(d.o); } }).catch((e) => { if (active) setError(errorText(e, (id?'Tidak dapat memuat operasi capture':'Unable to load capture operations'))); }); return () => { active = false; }; }, [id, fetchAll]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setError(''); setNotice(''); try { await fn(); setNotice(ok); apply(await fetchAll()); } catch (e) { setError(errorText(e, (id?'Aksi gagal':'Action failed'))); } };
  const tax = taxonomy.length ? taxonomy : initialTax;
  return <div className="space-y-5">
    <section className={card}><h1 className="text-xl font-bold">{id?'Operasi spesifikasi capture & koleksi':'Capture specification & collection operations'}</h1>
      {overview && <div className="mt-3 grid gap-3 sm:grid-cols-3 lg:grid-cols-6">{Object.entries(overview).map(([k, v]) => <div key={k} className="rounded-xl border border-[var(--egvox-border-default)] p-3"><p className="text-[11px] text-[var(--egvox-text-muted)]">{k.replaceAll('_', ' ')}</p><p className="text-lg font-bold tabular-nums">{v}</p></div>)}</div>}</section>
    <Notice error={error} notice={notice} />
    <section className={card}><h2 className="font-bold">{id?'Taksonomi capture':'Capture taxonomy'}</h2>
      <div className="mt-2 space-y-1">{tax.map((t) => <div key={t.id} className="flex flex-wrap items-center justify-between gap-2 text-sm" style={{ paddingLeft: (t.level - 1) * 16 }}>
        <span>{id ? t.label_id : t.label_en} <span className="text-xs text-[var(--egvox-text-muted)]">/ {id ? t.label_en : t.label_id} · {t.slug}{t.sensitive ? (id ? ' · sensitif' : ' · sensitive') : ''}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={t.status} />
          {t.sensitive && !t.policy_reviewed_at && <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/capture/taxonomy/' + t.id, { method: 'PATCH', body: JSON.stringify({ policy_reviewed: true }) }), (id?'Review kebijakan tercatat.':'Policy review recorded.'))}>{id?'Catat review kebijakan':'Record policy review'}</button>}
          <button type="button" className={secondaryBtn} onClick={() => void act(() => egvoxApi('/admin/capture/taxonomy/' + t.id, { method: 'PATCH', body: JSON.stringify({ status: t.status === 'active' ? 'inactive' : 'active' }) }), (id?'Kategori diperbarui.':'Category updated.'))}>{t.status === 'active' ? (id ? 'Nonaktifkan' : 'Deactivate') : (id ? 'Aktifkan' : 'Activate')}</button></span></div>)}</div>
      <form className="mt-4 grid gap-2 md:grid-cols-6" onSubmit={(e) => { e.preventDefault(); void act(() => egvoxApi('/admin/capture/taxonomy', { method: 'POST', body: JSON.stringify({ ...node, parent_id: node.parent_id || null }) }), (id?'Kategori ditambahkan.':'Category added.')); }}>
        <input required placeholder="slug" pattern="[a-z0-9]+(-[a-z0-9]+)*" value={node.slug} onChange={(e) => setNode({ ...node, slug: e.target.value })} className={input} />
        <select value={node.parent_id} onChange={(e) => setNode({ ...node, parent_id: e.target.value })} className={input}><option value="">{id?'(tingkat atas)':'(top level)'}</option>{tax.filter((t) => t.level < 3).map((t) => <option key={t.id} value={t.id}>{'— '.repeat(t.level - 1)}{id ? t.label_id : t.label_en}</option>)}</select>
        <input required placeholder={id?'Label (EN)':'Label (EN)'} value={node.label_en} onChange={(e) => setNode({ ...node, label_en: e.target.value })} className={input} />
        <input required placeholder={id?'Label (ID)':'Label (ID)'} value={node.label_id} onChange={(e) => setNode({ ...node, label_id: e.target.value })} className={input} />
        <label className="flex items-center gap-2 text-xs"><input type="checkbox" checked={node.sensitive} onChange={(e) => setNode({ ...node, sensitive: e.target.checked })} />{id?'Sensitif (perlu review kebijakan)':'Sensitive (needs policy review)'}</label>
        <button className={primaryBtn}>{id?'Tambah':'Add'}</button></form></section>
    <section className={card + ' space-y-3'}><h2 className="font-bold">{id?'Template spesifikasi capture':'Capture specification templates'}</h2>
      {templates.map((t) => <p key={t.id} className="text-sm">{t.name} <span className="text-xs text-[var(--egvox-text-muted)]">· {t.slug} · v{t.current_version} · {Object.keys(t.fields || {}).length} field</span></p>)}
      {!templates.length && <p className="text-sm text-[var(--egvox-text-muted)]">{id?'Belum ada template.':'No templates yet.'}</p>}
      <form className="grid gap-2" onSubmit={(e) => { e.preventDefault(); void act(async () => { await egvoxApi('/admin/capture/templates', { method: 'POST', body: JSON.stringify({ ...tpl, fields: Object.fromEntries(Object.entries(tplFields).map(([k, v]) => [k, { requirement: v.requirement }])) }) }); setTpl({ slug: '', name: '', description: '' }); setTplFields({}); }, (id?'Template diterbitkan.':'Template published.')); }}>
        <div className="grid gap-2 md:grid-cols-3"><input required placeholder="slug" pattern="[a-z0-9]+(-[a-z0-9]+)*" value={tpl.slug} onChange={(e) => setTpl({ ...tpl, slug: e.target.value })} className={input} />
          <input required minLength={3} placeholder={id?'Nama':'Name'} value={tpl.name} onChange={(e) => setTpl({ ...tpl, name: e.target.value })} className={input} />
          <input placeholder={id?'Deskripsi':'Description'} value={tpl.description} onChange={(e) => setTpl({ ...tpl, description: e.target.value })} className={input} /></div>
        <p className="text-xs text-[var(--egvox-text-muted)]">{id?'Pilih field dan status default (template tidak berisi nilai).':'Select fields and default requirement (templates carry no values).'}</p>
        <div className="grid gap-1 md:grid-cols-2">{fields.map((f) => <label key={f.key} className="flex items-center justify-between gap-2 text-xs"><span>{id ? f.label_id : f.label_en}</span>
          <select value={tplFields[f.key]?.requirement || ''} onChange={(e) => setTplFields(e.target.value ? { ...tplFields, [f.key]: { requirement: e.target.value as FieldValue['requirement'], value: null } } : Object.fromEntries(Object.entries(tplFields).filter(([k]) => k !== f.key)))} className={input + ' mt-0 w-40'}>
            <option value="">{id?'(tidak ada di template)':'(not in template)'}</option><option value="required">{id ? 'wajib' : 'required'}</option><option value="optional">{id ? 'opsional' : 'optional'}</option><option value="not_applicable">{id ? 'tidak berlaku' : 'not applicable'}</option></select></label>)}</div>
        <div><button className={primaryBtn} disabled={!Object.keys(tplFields).length}>{id?'Terbitkan template':'Publish template'}</button></div></form>
    </section>
    <section className={card}><h2 className="font-bold">{id?'Kiriman media':'Media submissions'}</h2><p className="mt-1 text-sm text-[var(--egvox-text-secondary)]">{id?'File terkirim dan validasi teknisnya ada di modul Upload / Karantina; batch review, keputusan, dan penerimaan ada di modul Quality Assurance.':'Submitted files and their technical validation are in the Uploads / Quarantine modules; review batches, decisions and acceptance are in the Quality Assurance module.'}</p>
</section>
  </div>;
};
