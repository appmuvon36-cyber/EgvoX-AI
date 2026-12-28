'use client';
// Capture C3 — task release (FR-C-90, FR-C-98): draft from a Work Order or official work package, rights checklist, release and revoke.
import React, { useCallback, useEffect, useState } from 'react';
import { CheckCircle2, CircleAlert } from 'lucide-react';
import { audioLabel, buildTask, copyTask, durationLabel, emptyTaskForm, GATE_ITEMS, releaseGate, taskProblems, ttlSeconds, type AdminProfile, type AdminQaPolicy, type AdminTask, type GateItem, type Localized,
  type StaffGateItem, type TaskForm, type TaskSource } from '@/lib/capture-admin';
import { countryName } from '@/lib/countries';
import { EgvoxApiError, egvoxApi, egvoxPublicApi } from '@/lib/egvox-api';
import type { CountryConfig } from '@/lib/global-config';
import { ActionNotice, Bilingual, ConfirmDialog, fetchAll, Group, Labelled, muted, send, useCaptureAction, useT, when } from './capture-admin-ui';
import { card, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

type SourceItem = { source: TaskSource | null; kind: TaskSource['kind']; code: string; title: string | null; organization_name: string | null; status: string; outcome: string;
  specification: { title: string | null; version: number; fields: Record<string, { requirement: string; value: unknown }> } | null; has_sop: boolean };
type Page = { items: AdminTask[]; next_cursor: string | null };
const STAFF: StaffGateItem[] = ['training_permission_recorded', 'export_scope_recorded'];
const isStaff = (k: GateItem): k is StaffGateItem => (STAFF as string[]).includes(k);
const timeZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone;

function useKindLabel() { const { t } = useT(); return (kind: TaskSource['kind']) => (kind === 'work_order_binding' ? 'Work Order' : t('Official Project work package', 'Paket kerja Official Project')); }

export const CaptureTasksView: React.FC<{ profiles: AdminProfile[] | null }> = ({ profiles }) => {
  const { t, locale } = useT(); const kindLabel = useKindLabel(); const action = useCaptureAction(); const { fail } = action;
  const [items, setItems] = useState<AdminTask[] | null>(null); const [next, setNext] = useState<string | null>(null); const [loadedAt, setLoadedAt] = useState(0); const [failed, setFailed] = useState(false);
  const [draft, setDraft] = useState<{ key: number; form: TaskForm } | null>(null); const [open, setOpen] = useState('');
  // Read again for each new draft, because a policy may have been published in the meantime. null: not loaded.
  const [policies, setPolicies] = useState<AdminQaPolicy[] | null>(null); const draftKey = draft?.key;
  useEffect(() => { let active = true; void fetchAll<AdminQaPolicy>('/admin/capture/qa-policies').then((x) => { if (active) setPolicies(x.filter((p) => p.status === 'published')); }).catch(() => { if (active) setPolicies(null); }); return () => { active = false; }; }, [draftKey]);
  const published = (profiles || []).filter((p) => p.status === 'published');
  const count = items?.length || 0;
  const reload = useCallback(async (limit = 20) => { const page = await egvoxApi<Page>(`/admin/capture/tasks?limit=${Math.min(100, Math.max(20, limit))}`);
    setItems(page.items); setNext(page.next_cursor); setLoadedAt(Date.now()); setFailed(false); }, []);
  const load = useCallback(async () => { try { await reload(); } catch (e) { setFailed(true); await fail(e); } }, [reload, fail]);
  useEffect(() => { const timer = window.setTimeout(() => void load(), 0); return () => window.clearTimeout(timer); }, [load]);
  const more = () => action.run(async () => { const page = await egvoxApi<Page>(`/admin/capture/tasks?limit=20&cursor=${encodeURIComponent(next || '')}`); setItems((x) => [...(x || []), ...page.items.filter((n) => !x?.some((o) => o.id === n.id))]); setNext(page.next_cursor); });
  const replace = (task: AdminTask) => setItems((x) => (x || []).map((o) => (o.id === task.id ? task : o)));
  const begin = (form: TaskForm) => { action.clear(); setDraft({ key: Date.now(), form }); };
  const created = async (task: AdminTask) => { setDraft(null); setItems((x) => [task, ...(x || [])]); setOpen(task.id); await action.run(async () => undefined, t('Draft saved.', 'Draf disimpan.')); };
  return <section className={card + ' space-y-3'}>
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h2 className="font-bold">{t('Capture tasks', 'Task Capture')}</h2>
      <p className={muted}>{t('A released task is visible to eligible contributors in the EgvoX Capture app.', 'Task yang dirilis dapat dilihat kontributor yang memenuhi syarat di aplikasi EgvoX Capture.')}</p></div>
      {!draft && items ? <div className="sm:text-right"><button type="button" className={primaryBtn} disabled={!published.length} aria-describedby={published.length ? undefined : 'capture-needs-profile'} onClick={() => begin(emptyTaskForm())}>{t('Create draft task', 'Buat draf task')}</button>
        {profiles && !published.length ? <p id="capture-needs-profile" className={muted + ' mt-1'}>{t('Publish a recording profile first.', 'Terbitkan profil rekam lebih dulu.')}</p> : null}</div> : null}</div>
    <ActionNotice action={action} onVerified={failed ? load : undefined} />
    {failed && !action.needsMfa ? <button type="button" className={secondaryBtn} onClick={() => void load()}>{t('Try again', 'Coba lagi')}</button> : null}
    {draft ? <TaskEditor key={draft.key} initial={draft.form} profiles={published} policies={policies} onCancel={() => setDraft(null)} onCreated={(task) => void created(task)} /> : null}
    {!items ? (failed ? null : <LoadingBlock />) : !items.length ? <p className="text-sm text-[var(--egvox-text-muted)]">{t('No Capture tasks yet', 'Belum ada task Capture')}</p>
      : <div className="overflow-x-auto"><table className="w-full min-w-[720px] text-sm"><thead><tr className="text-left text-xs text-[var(--egvox-text-muted)]">
        {[t('Title', 'Judul'), t('Source', 'Sumber'), t('Window', 'Jendela waktu'), t('Countries', 'Negara'), t('Recordings', 'Rekaman'), 'Status', t('Actions', 'Aksi')].map((h) => <th key={h} scope="col" className="py-1 pr-3">{h}</th>)}</tr></thead>
        <tbody>{items.map((task) => { const { input: x, source_summary: s } = task; return <tr key={task.id} className="border-t border-[var(--egvox-border-default)]">
          <th scope="row" className="max-w-56 py-2 pr-3 text-left font-semibold [overflow-wrap:anywhere]">{x.title}</th>
          <td className="pr-3">{kindLabel(x.source.kind)}<span className={muted + ' block'}>{s?.code || (x.source.kind === 'work_order_binding' ? x.source.work_order_id : x.source.work_package_id).slice(0, 8)}</span></td>
          <td className="pr-3 text-xs">{when(x.window_start, locale)}<span className="block">{when(x.window_end, locale)}</span></td><td className="pr-3">{x.allowed_countries.join(', ')}</td>
          <td className="pr-3 text-xs tabular-nums">{t(`Held: ${task.slots_held} of ${x.slots_total}`, `Tertahan: ${task.slots_held} dari ${x.slots_total}`)}</td><td className="pr-3"><StatusPill value={task.state} /></td>
          <td className="py-2"><div className="flex flex-wrap gap-2"><button type="button" className={secondaryBtn} aria-expanded={open === task.id} onClick={() => setOpen(open === task.id ? '' : task.id)}>{t('Details', 'Detail')}</button>
            <button type="button" className={secondaryBtn} disabled={!published.length} onClick={() => begin(copyTask(x))}>{t('Copy as new draft', 'Salin sebagai draf baru')}</button></div></td></tr>; })}</tbody></table></div>}
    {next ? <button type="button" className={secondaryBtn} disabled={action.busy} onClick={() => void more()}>{t('Load more', 'Muat lagi')}</button> : null}
    {items?.filter((task) => task.id === open).map((task) => <TaskDetail key={task.id} task={task} policies={policies} profile={profiles?.find((p) => p.id === task.input.profile_version_id)} ended={loadedAt >= new Date(task.input.window_end).getTime()}
      onChange={replace} onReload={() => reload(count)} />)}
  </section>;
};

// ---------------------------------------------------------------------------------------------------------- one task
const TaskDetail: React.FC<{ task: AdminTask; policies: AdminQaPolicy[] | null; profile?: AdminProfile; ended: boolean; onChange: (t: AdminTask) => void; onReload: () => Promise<void> }> = ({ task, policies, profile, ended, onChange, onReload }) => {
  const { t, locale } = useT(); const action = useCaptureAction(); const dialog = useCaptureAction(); const { clear } = dialog;
  const [staff, setStaff] = useState<Record<StaffGateItem, boolean>>({ training_permission_recorded: false, export_scope_recorded: false });
  const [confirm, setConfirm] = useState<'' | 'release' | 'revoke'>(''); const [reason, setReason] = useState('');
  const { input: x } = task; const gate = releaseGate(task, staff); const ready = GATE_ITEMS.every((k) => gate[k]);
  const close = useCallback(() => { setConfirm(''); clear(); }, [clear]);
  const labels: Record<GateItem, [string, string]> = {
    purpose_recorded: [t('Purpose is written in English and Indonesian', 'Tujuan tertulis dalam bahasa Inggris dan Indonesia'), t('Write the purpose in both languages.', 'Isi tujuan dalam dua bahasa.')],
    contributor_consent_ready: [t('Consent document is published for every country', 'Dokumen persetujuan terbit untuk setiap negara'), t('Publish the consent document for every country, in English and Indonesian.', 'Terbitkan dokumen persetujuan untuk setiap negara, dalam bahasa Inggris dan Indonesia.')],
    bystander_rules_ready: [t('Procedure covers other people in view', 'Prosedur mengatur orang lain yang terekam'), t('Bind a specification that has a procedure (SOP), then copy this task.', 'Ikat spesifikasi yang punya prosedur (SOP), lalu salin task ini.')],
    prohibited_scenes_ready: [t('Prohibited scenes and minimum age are set for every country', 'Adegan terlarang dan usia minimum ada untuk setiap negara'), t('Publish the prohibited scenes and set the minimum age for every country.', 'Terbitkan daftar adegan terlarang dan isi usia minimum setiap negara.')],
    audio_policy_decided: [t('Audio is set to on or off', 'Audio ditetapkan hidup atau mati'), t('Choose a published profile with audio on or off.', 'Pilih profil terbit dengan audio hidup atau mati.')],
    retention_ready: [t('Retention policy is approved', 'Kebijakan retensi disetujui'), t('Approve the retention policies in Compliance.', 'Setujui kebijakan retensi di modul Kepatuhan.')],
    training_permission_recorded: [t('I checked that the terms state whether AI training is allowed', 'Saya sudah memeriksa bahwa term menyatakan boleh atau tidaknya pelatihan AI'), t('Read the terms. "Not allowed" is a valid answer.', 'Baca term. "Tidak diizinkan" adalah jawaban yang sah.')],
    export_scope_recorded: [t('I checked that the terms state who may receive the videos', 'Saya sudah memeriksa bahwa term menyatakan siapa yang boleh menerima video'), t('Read the terms.', 'Baca term.')],
  };
  const release = async () => {
    const ok = await dialog.run(async () => {
      try { onChange(await send<AdminTask>('POST', `/admin/capture/tasks/${task.id}/release`, gate)); }
      catch (e) {
        if (!(e instanceof EgvoxApiError) || e.code !== 'rights_gate_incomplete') throw e;
        // The evidence changed since it was loaded: show the current state and go to the first missing item.
        const first = Array.isArray(e.details.missing) ? String(e.details.missing[0]) : '';
        setConfirm(''); await onReload(); await action.fail(e); window.setTimeout(() => document.getElementById(`gate-${task.id}-${first}`)?.focus(), 0);
        return;
      }
      setConfirm(''); await action.run(async () => undefined, t('Task released.', 'Task dirilis.'));
    });
    return ok;
  };
  const revoke = async () => { if (await dialog.run(async () => onChange(await send<AdminTask>('POST', `/admin/capture/tasks/${task.id}/revoke`, { reason: reason.trim() })))) { setConfirm(''); setReason(''); await action.run(async () => undefined, t('Task revoked.', 'Task dicabut.')); } };
  const both = (title: string, list: Localized[], ordered = false) => <div><p className="font-semibold">{title}</p><div className="grid gap-x-4 sm:grid-cols-2">{(['en', 'id'] as const).map((lang) => { const List = ordered ? 'ol' : 'ul';
    return <List key={lang} lang={lang} className={(ordered ? 'list-decimal' : 'list-disc') + ' space-y-1 pl-5 [overflow-wrap:anywhere]'}>{list.map((v, i) => <li key={i}>{v[lang]}</li>)}</List>; })}</div></div>;
  return <article className="space-y-4 rounded-xl border border-[var(--egvox-border-default)] p-4 text-sm" aria-label={x.title}>
    <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-bold [overflow-wrap:anywhere]">{x.title}</h3><StatusPill value={task.state} /></div>
    <ActionNotice action={action} />
    {task.source_summary ? <p className={muted}>{[task.source_summary.code, task.source_summary.title, task.source_summary.organization_name].filter(Boolean).join(' · ')}</p> : null}
    {task.state === 'draft' && ended ? <p className="font-semibold">{t('The closing date has passed. Copy this task to use it again.', 'Tanggal tutup sudah lewat. Salin task ini untuk memakainya lagi.')}</p> : null}
    <dl className="grid gap-3 text-xs sm:grid-cols-2 lg:grid-cols-4">{([[t('Recording profile', 'Profil rekam'), profile ? `${profile.profile.profile_key} v${profile.profile.version}` : x.profile_version_id.slice(0, 8)],
      [t('Total recordings', 'Jumlah rekaman'), String(x.slots_total)], [t('Recordings per contributor', 'Rekaman per kontributor'), String(x.slots_per_contributor)], [t('Reservation time limit', 'Batas waktu reservasi'), durationLabelLong(x.reservation_ttl_seconds, t)], [t('Quality rules', 'Aturan kualitas'), policyName(x.qa_policy_version_id, policies, t)]] as const)
      .map(([k, v]) => <div key={k}><dt className="text-[var(--egvox-text-muted)]">{k}</dt><dd className="font-semibold [overflow-wrap:anywhere]">{v}</dd></div>)}</dl>
    <details><summary className="cursor-pointer text-xs font-semibold">{t('Text shown to contributors', 'Teks yang dilihat kontributor')}</summary><div className="mt-2 space-y-3 text-xs">
      {both(t('Why this video is recorded', 'Tujuan video ini direkam'), [x.content.purpose])}{both(t('Steps in order', 'Langkah berurutan'), x.content.steps, true)}
      {x.content.required_objects.length ? both(t('Required objects, from the profile', 'Objek wajib, dari profil'), x.content.required_objects.map((o) => o.label)) : null}{both(t('Acceptance criteria', 'Kriteria penerimaan'), x.content.acceptance_criteria)}</div></details>
    {task.state === 'draft' ? <div><h4 className="font-bold">{t('Rights checklist', 'Daftar periksa hak')}</h4><ul className="mt-2 divide-y divide-[var(--egvox-border-default)]">{GATE_ITEMS.map((k) => { const [name, todo] = labels[k]; const met = gate[k]; const Icon = met ? CheckCircle2 : CircleAlert;
      const mark = <Icon aria-hidden className={'mt-0.5 h-4 w-4 shrink-0 ' + (met ? 'text-[var(--egvox-success)]' : 'text-[var(--egvox-warning)]')} />;
      return <li key={k} id={isStaff(k) ? undefined : `gate-${task.id}-${k}`} tabIndex={isStaff(k) ? undefined : -1} className="py-2">{isStaff(k)
        ? <label className="flex items-start gap-2"><input id={`gate-${task.id}-${k}`} type="checkbox" className="mt-1" checked={staff[k]} onChange={(e) => setStaff({ ...staff, [k]: e.target.checked })} /><span>{name}{met ? null : <span className={muted + ' block'}>{todo}</span>}</span></label>
        : <div className="flex items-start gap-2">{mark}<span>{name}<span className={muted + ' block'}>{met ? t('Verified by the system', 'Terbukti di sistem') : `${t('Missing', 'Belum ada')}. ${todo}`}</span></span></div>}</li>; })}</ul></div> : null}
    <div className="flex flex-wrap items-center gap-2">
      {task.state === 'draft' ? <><button type="button" className={primaryBtn} disabled={!ready || ended} onClick={() => setConfirm('release')}>{t('Release task', 'Rilis task')}</button>
        <button type="button" className={secondaryBtn} disabled={action.busy} onClick={() => void action.run(onReload)}>{t('Check again', 'Periksa ulang')}</button></> : null}
      {task.state === 'draft' || task.state === 'released' ? <button type="button" className={secondaryBtn} onClick={() => setConfirm('revoke')}>{t('Revoke task', 'Cabut task')}</button> : null}
      {task.rights_gate_passed_at ? <span className={muted}>{t('Rights confirmed', 'Hak dikonfirmasi')}: {when(task.rights_gate_passed_at, locale)}</span> : null}</div>
    <ConfirmDialog open={confirm === 'release'} title={t('Release task', 'Rilis task')} confirmLabel={t('Release task', 'Rilis task')} busy={dialog.busy} action={dialog} onClose={close} onConfirm={() => void release()}>
      <p>{t(`Release "${x.title}"? Eligible contributors can take it as soon as it opens.`, `Rilis "${x.title}"? Kontributor yang memenuhi syarat dapat mengambilnya begitu task dibuka.`)}</p></ConfirmDialog>
    <ConfirmDialog danger open={confirm === 'revoke'} title={t('Revoke task', 'Cabut task')} confirmLabel={t('Revoke task', 'Cabut task')} busy={dialog.busy} disabled={reason.trim().length < 5} action={dialog} onClose={close} onConfirm={() => void revoke()}>
      <p>{t(`Revoke "${x.title}"? About ${task.slots_held} open reservations end now. Submitted recordings are kept. This cannot be undone.`, `Cabut "${x.title}"? Sekitar ${task.slots_held} reservasi terbuka langsung berakhir. Rekaman yang sudah dikirim tetap disimpan. Tindakan ini tidak dapat dibatalkan.`)}</p>
      <Labelled label={t('Reason (5 to 500 characters)', 'Alasan (5 sampai 500 karakter)')}><textarea rows={3} maxLength={500} className={input} value={reason} onChange={(e) => setReason(e.target.value)} /></Labelled></ConfirmDialog>
  </article>;
};

function policyName(id: string | null | undefined, policies: AdminQaPolicy[] | null, t: (en: string, id: string) => string): string {
  if (!id) return t('None, reviewed by people only', 'Tidak ada, hanya ditinjau orang');
  const found = policies?.find((p) => p.id === id); return found ? `${t('Version', 'Versi')} ${found.policy.version}` : id.slice(0, 8);
}

function durationLabelLong(seconds: number, t: (en: string, id: string) => string): string {
  const hours = Math.floor(seconds / 3600); const rest = (seconds % 3600) * 1000;
  return [hours ? `${hours} ${t('h', 'jam')}` : '', rest ? durationLabel(rest, t) : ''].filter(Boolean).join(' ');
}

// ---------------------------------------------------------------------------------------------------------- new draft
const TaskEditor: React.FC<{ initial: TaskForm; profiles: AdminProfile[]; policies: AdminQaPolicy[] | null; onCancel: () => void; onCreated: (task: AdminTask) => void }> = ({ initial, profiles, policies, onCancel, onCreated }) => {
  const { t, locale } = useT(); const kindLabel = useKindLabel(); const action = useCaptureAction(); const { clear } = action;
  const [f, setF] = useState(initial); const [problems, setProblems] = useState<string[]>([]); const [review, setReview] = useState(false);
  const set = (patch: Partial<TaskForm>) => { setProblems([]); setF((x) => ({ ...x, ...patch })); };
  const profile = profiles.find((p) => p.id === f.profileId)?.profile; const keys = profile?.detection.required_objects.map((o) => o.key) || [];
  const close = useCallback(() => { setReview(false); clear(); }, [clear]);
  const check = (e: React.FormEvent) => { e.preventDefault(); const found = taskProblems(f, keys, t); setProblems(found); if (!found.length) setReview(true); };
  const save = async () => { let task: AdminTask | null = null; if (await action.run(async () => { task = await send<AdminTask>('POST', '/admin/capture/tasks', buildTask(f, keys)); }) && task) onCreated(task); };
  const zone = timeZone();
  const whole = (key: 'slots' | 'perContributor' | 'ttlHours' | 'ttlMinutes', props: React.InputHTMLAttributes<HTMLInputElement>) => <input type="number" inputMode="numeric" step={1} className={input} value={f[key]} onChange={(e) => set({ [key]: e.target.value })} {...props} />;
  return <form className="space-y-5 rounded-xl border border-[var(--egvox-border-default)] p-4" onSubmit={check}>
    <p className={muted}>{t('A saved draft cannot be edited. Check it before you save.', 'Draf yang tersimpan tidak dapat diubah. Periksa sebelum menyimpan.')}</p>
    <Group title={t('Source', 'Sumber')}><Labelled label={t('Type', 'Jenis')} className="sm:max-w-sm"><select required className={input} value={f.kind} onChange={(e) => set({ kind: e.target.value as TaskForm['kind'], source: null, sourceLabel: '' })}><option value="">{t('Choose', 'Pilih')}</option>
      {(['work_order_binding', 'official_work_package'] as const).map((k) => <option key={k} value={k}>{kindLabel(k)}</option>)}</select></Labelled>
      {f.kind ? <SourcePicker key={f.kind} kind={f.kind} value={f.source} onChange={(source, sourceLabel) => set({ source, sourceLabel })} /> : null}</Group>
    <Group title={t('Content', 'Isi')}>
      <Labelled label={t('Title shown to contributors', 'Judul yang dilihat kontributor')}><input required minLength={3} maxLength={180} className={input} value={f.title} onChange={(e) => set({ title: e.target.value })} /></Labelled>
      <Bilingual multiline label={t('Why this video is recorded', 'Tujuan video ini direkam')} value={f.purpose} onChange={(purpose) => set({ purpose })} />
      <TextList title={t('Steps in order', 'Langkah berurutan')} item={['step', 'langkah']} add={t('Add step', 'Tambah langkah')} value={f.steps} onChange={(steps) => set({ steps })} />
      <TextList title={t('Acceptance criteria', 'Kriteria penerimaan')} item={['criterion', 'kriteria']} add={t('Add criterion', 'Tambah kriteria')} value={f.criteria} onChange={(criteria) => set({ criteria })} /></Group>
    <Group title={t('Recording profile', 'Profil rekam')}><Labelled label={t('Published profile', 'Profil terbit')} className="sm:max-w-sm"><select required className={input} value={profile ? f.profileId : ''} onChange={(e) => set({ profileId: e.target.value })}><option value="">{t('Choose', 'Pilih')}</option>
      {profiles.map((p) => <option key={p.id} value={p.id}>{p.profile.profile_key} v{p.profile.version}</option>)}</select></Labelled>
      {profile ? <p className={muted}>{profile.video.min_width} × {profile.video.min_height}, {profile.video.fps} fps, {durationLabel(profile.video.min_duration_ms, t)} – {durationLabel(profile.video.max_duration_ms, t)}, audio: {audioLabel(profile.video.audio, t)}</p> : null}
      {keys.length ? <div className="space-y-2"><p className="text-xs font-semibold">{t('Required objects, from the profile', 'Objek wajib, dari profil')}</p>{keys.map((key) =>
        <Bilingual key={key} label={key} value={f.labels[key] || { en: '', id: '' }} onChange={(v) => set({ labels: { ...f.labels, [key]: v } })} />)}</div> : null}</Group>
    <Group title={t('Quality rules', 'Aturan kualitas')}><Labelled label={t('Published rules (optional)', 'Aturan terbit (opsional)')} className="sm:max-w-sm"><select className={input} value={f.policyId} onChange={(e) => set({ policyId: e.target.value })}>
      <option value="">{t('None, reviewed by people only', 'Tidak ada, hanya ditinjau orang')}</option>{f.policyId && !policies?.some((p) => p.id === f.policyId) ? <option value={f.policyId}>{policyName(f.policyId, policies, t)}</option> : null}
      {policies?.map((p) => <option key={p.id} value={p.id}>{policyName(p.id, policies, t)}</option>)}</select></Labelled>
      <p className={muted}>{policies ? t('With rules, a recording can be sent to QA after its automated checks, or when their waiting time ends. A person always decides.', 'Dengan aturan, rekaman dapat dikirim ke QA setelah pemeriksaan otomatis selesai atau batas tunggunya habis. Keputusan selalu dibuat orang.')
        : t('The rules could not be loaded. You can save the task without them.', 'Aturan tidak dapat dimuat. Task tetap dapat disimpan tanpa aturan.')}</p></Group>
    <Group title={t('Recordings and time', 'Rekaman dan waktu')}><div className="grid gap-3 sm:grid-cols-2">
      <Labelled label={t('Total recordings', 'Jumlah rekaman')}>{whole('slots', { required: true, min: 1, max: 100000 })}</Labelled>
      {f.kind === 'official_work_package' ? <Labelled label={t('Recordings per contributor', 'Rekaman per kontributor')}>{whole('perContributor', { required: true, min: 1, max: 100000 })}</Labelled> : <span className="hidden sm:block" />}
      <Labelled label={t(`Opens (${zone})`, `Dibuka (${zone})`)}><input required type="datetime-local" className={input} value={f.start} onChange={(e) => set({ start: e.target.value })} /></Labelled>
      <Labelled label={t(`Closes (${zone})`, `Ditutup (${zone})`)}><input required type="datetime-local" className={input} value={f.end} onChange={(e) => set({ end: e.target.value })} /></Labelled></div>
      <fieldset className="min-w-0 text-xs sm:max-w-sm"><legend className="font-semibold">{t('Reservation time limit', 'Batas waktu reservasi')}</legend><div className="mt-1 grid grid-cols-2 gap-2">
        <Labelled label={t('Hours', 'Jam')}>{whole('ttlHours', { min: 0 })}</Labelled><Labelled label={t('Minutes', 'Menit')}>{whole('ttlMinutes', { min: 0, step: 'any' })}</Labelled></div></fieldset></Group>
    <Group title={t('Allowed countries', 'Negara yang diizinkan')}><CountryPicker value={f.countries} onChange={(countries) => set({ countries })} /></Group>
    {problems.length ? <ul role="alert" className="list-disc space-y-1 rounded-xl border border-red-300 bg-red-50 p-3 pl-7 text-sm text-red-800">{problems.map((p) => <li key={p}>{p}</li>)}</ul> : null}
    <div className="flex flex-wrap gap-2"><button type="submit" className={primaryBtn}>{t('Review draft', 'Tinjau draf')}</button><button type="button" className={secondaryBtn} onClick={onCancel}>{t('Cancel', 'Batal')}</button></div>
    <ConfirmDialog open={review} title={t('Save draft', 'Simpan draf')} confirmLabel={t('Save draft', 'Simpan draf')} busy={action.busy} action={action} onClose={close} onConfirm={() => void save()}>
      <dl className="space-y-2">{review ? ([[t('Title', 'Judul'), f.title], [t('Source', 'Sumber'), f.sourceLabel], [t('Recording profile', 'Profil rekam'), profile ? `${profile.profile_key} v${profile.version}` : ''],
        [t('Quality rules', 'Aturan kualitas'), policyName(f.policyId, policies, t)], [t('Steps in order', 'Langkah berurutan'), String(f.steps.length)], [t('Acceptance criteria', 'Kriteria penerimaan'), String(f.criteria.length)],
        [t('Total recordings', 'Jumlah rekaman'), f.slots], ...(f.kind === 'official_work_package' ? [[t('Recordings per contributor', 'Rekaman per kontributor'), f.perContributor]] : []),
        [t(`Window (${zone})`, `Jendela waktu (${zone})`), `${when(f.start, locale)} – ${when(f.end, locale)}`], [t('Allowed countries', 'Negara yang diizinkan'), f.countries.map((c) => countryName(c, locale)).join(', ')],
        [t('Reservation time limit', 'Batas waktu reservasi'), durationLabelLong(ttlSeconds(f), t)]] as string[][]).map(([k, v]) => <div key={k} className="grid grid-cols-[9rem_minmax(0,1fr)] gap-2"><dt className="text-[var(--egvox-text-muted)]">{k}</dt><dd className="font-semibold [overflow-wrap:anywhere]">{v}</dd></div>) : null}</dl>
      <p>{t('A saved draft cannot be edited. Check it before you save.', 'Draf yang tersimpan tidak dapat diubah. Periksa sebelum menyimpan.')}</p></ConfirmDialog>
  </form>;
};

const TextList: React.FC<{ title: string; item: [string, string]; add: string; value: Localized[]; onChange: (next: Localized[]) => void }> = ({ title, item, add, value, onChange }) => {
  const { t } = useT(); const name = t(...item);
  const move = (i: number, by: number) => { const next = [...value]; [next[i], next[i + by]] = [next[i + by], next[i]]; onChange(next); };
  return <fieldset className="min-w-0 space-y-2"><legend className="text-xs font-semibold">{title}</legend>{value.map((v, i) => <div key={i} className="space-y-2 rounded-lg border border-[var(--egvox-border-default)] p-3">
    <Bilingual multiline label={`${name.charAt(0).toUpperCase()}${name.slice(1)} ${i + 1}`} value={v} onChange={(x) => onChange(value.map((o, j) => (j === i ? x : o)))} />
    <div className="flex flex-wrap gap-2"><button type="button" className={secondaryBtn} disabled={!i} aria-label={t(`Move ${name} ${i + 1} up`, `Pindahkan ${name} ${i + 1} ke atas`)} onClick={() => move(i, -1)}>{t('Up', 'Naik')}</button>
      <button type="button" className={secondaryBtn} disabled={i === value.length - 1} aria-label={t(`Move ${name} ${i + 1} down`, `Pindahkan ${name} ${i + 1} ke bawah`)} onClick={() => move(i, 1)}>{t('Down', 'Turun')}</button>
      <button type="button" className={secondaryBtn} disabled={value.length === 1} aria-label={t(`Remove ${name} ${i + 1}`, `Hapus ${name} ${i + 1}`)} onClick={() => onChange(value.filter((_, j) => j !== i))}>{t('Remove', 'Hapus')}</button></div></div>)}
    <button type="button" className={secondaryBtn} disabled={value.length >= 50} onClick={() => onChange([...value, { en: '', id: '' }])}>{add}</button></fieldset>;
};

const SourcePicker: React.FC<{ kind: TaskSource['kind']; value: TaskSource | null; onChange: (source: TaskSource, label: string) => void }> = ({ kind, value, onChange }) => {
  const { t } = useT(); const action = useCaptureAction(); const { fail, clear } = action;
  const [q, setQ] = useState(''); const [items, setItems] = useState<SourceItem[] | null>(null); const [attempt, setAttempt] = useState(0);
  useEffect(() => { let active = true; const timer = window.setTimeout(async () => {
    try { const r = await egvoxApi<{ items: SourceItem[] }>(`/admin/capture/task-sources?${new URLSearchParams({ kind, limit: '50', ...(q.trim() ? { q: q.trim() } : {}) })}`); if (active) { setItems(r.items); clear(); } }
    catch (e) { if (active) { setItems([]); await fail(e); } } }, q ? 300 : 0); return () => { active = false; window.clearTimeout(timer); }; }, [kind, q, attempt, fail, clear]);
  const outcome: Record<string, string> = { not_active: t('Not active', 'Tidak aktif'), not_contribution: t('Not for data contributors', 'Bukan untuk kontributor data'), specification_missing: t('No capture specification is bound yet', 'Belum ada spesifikasi capture yang terikat'),
    specification_ambiguous: t('Its Work Orders use different specification versions', 'Work Order di dalamnya memakai versi spesifikasi yang berbeda') };
  const text = (v: unknown) => (Array.isArray(v) ? v.join(', ') : String(v));
  return <div className="space-y-2"><Labelled label={t('Search by code, project or organization', 'Cari kode, project, atau organisasi')} className="sm:max-w-sm"><input type="search" maxLength={80} className={input} value={q} onChange={(e) => setQ(e.target.value)} /></Labelled>
    <ActionNotice action={action} onVerified={() => setAttempt((n) => n + 1)} />
    {!items ? <LoadingBlock /> : !items.length ? (action.error ? null : <p className={muted}>{t('Nothing matches.', 'Tidak ada yang cocok.')}</p>)
      : <ul className="max-h-80 divide-y divide-[var(--egvox-border-default)] overflow-y-auto rounded-lg border border-[var(--egvox-border-default)]">{items.map((x) => { const { source, specification: spec } = x; const chosen = Boolean(source && value && JSON.stringify(source) === JSON.stringify(value));
        const fields = Object.entries(spec?.fields || {}).filter(([, v]) => v.requirement !== 'not_applicable' && v.value !== null && v.value !== undefined && v.value !== '');
        return <li key={x.kind + x.code} className="p-3 text-xs"><label className={'flex items-start gap-2 ' + (source ? '' : 'text-[var(--egvox-text-muted)]')}>
          <input type="radio" name="capture-task-source" className="mt-0.5" disabled={!source} checked={chosen} onChange={() => { if (source) onChange(source, [x.code, x.title].filter(Boolean).join(' · ')); }} />
          <span className="min-w-0 [overflow-wrap:anywhere]"><b>{x.code}</b>{x.title ? ` · ${x.title}` : ''}<span className="block text-[var(--egvox-text-muted)]">{x.organization_name || '—'}</span>
            {source ? <span className="block">{source.kind === 'work_order_binding' ? t(`Bound specification version ${source.binding_version}`, `Versi spesifikasi terikat ${source.binding_version}`) : t('Specification bound', 'Spesifikasi terikat')}{spec ? ` (${[spec.title, `v${spec.version}`].filter(Boolean).join(' ')})` : ''}</span>
              : <span className="block font-semibold">{outcome[x.outcome] || x.outcome.replaceAll('_', ' ')}</span>}
            {source && !x.has_sop ? <span className="block font-semibold">{t('No procedure (SOP) is bound, so this task cannot be released.', 'Belum ada prosedur (SOP) terikat, jadi task ini tidak dapat dirilis.')}</span> : null}</span></label>
          {chosen && fields.length ? <details className="mt-2 pl-6"><summary className="cursor-pointer font-semibold">{t('Specification limits', 'Batas dari spesifikasi')}</summary><dl className="mt-1 space-y-1">{fields.map(([k, v]) =>
            <div key={k} className="flex flex-wrap gap-x-2"><dt className="text-[var(--egvox-text-muted)]">{k.replaceAll('_', ' ')}</dt><dd className="[overflow-wrap:anywhere]">{text(v.value)}</dd></div>)}</dl></details> : null}</li>; })}</ul>}</div>;
};

/** Countries with their own configuration, marked when a document or the minimum age still blocks a release there. */
const CountryPicker: React.FC<{ value: string[]; onChange: (next: string[]) => void }> = ({ value, onChange }) => {
  const { t, locale } = useT(); const [items, setItems] = useState<{ code: string; ready: boolean }[] | null>(null); const [error, setError] = useState('');
  useEffect(() => { let active = true; void (async () => { try {
    const { items: countries } = await egvoxPublicApi<{ items: CountryConfig[] }>('/global/countries');
    const published = async (cc: string) => (await Promise.all(['capture_consent', 'capture_prohibited_scenes'].flatMap((kind) => ['en', 'id'].map((lang) =>
      egvoxPublicApi<{ country_code: string; locale: string }>(`/global/legal/${kind}?country=${cc}&locale=${lang}`).then((d) => d.country_code === cc && d.locale === lang).catch(() => false))))).every(Boolean);
    const list = await Promise.all(countries.filter((c) => c.country_code !== 'ZZ').map(async (c) => ({ code: c.country_code, ready: Boolean(c.capture_minimum_age) && await published(c.country_code) })));
    if (active) setItems(list);
  } catch { if (active) setError(t('Unable to load the countries', 'Tidak dapat memuat daftar negara')); } })(); return () => { active = false; }; }, [t]);
  if (error) return <Notice error={error} />; if (!items) return <LoadingBlock />;
  // A copied task may name a country that is no longer configured; keep it visible so it can be removed.
  const all = [...items, ...value.filter((c) => !items.some((x) => x.code === c)).map((code) => ({ code, ready: false }))];
  return <div className="grid gap-x-4 gap-y-1 text-xs sm:grid-cols-2">{all.map(({ code, ready }) => <label key={code} className="flex min-h-8 items-start gap-2"><input type="checkbox" className="mt-0.5" checked={value.includes(code)} onChange={() => onChange(value.includes(code) ? value.filter((c) => c !== code) : [...value, code])} />
    <span>{countryName(code, locale)} ({code}){ready ? null : <span className="block text-[var(--egvox-warning)]">{t('Documents or minimum age missing', 'Dokumen atau usia minimum belum ada')}</span>}</span></label>)}
    {!all.length ? <p className={muted}>{t('No country has its own configuration yet.', 'Belum ada negara dengan konfigurasi sendiri.')}</p> : null}</div>;
};
