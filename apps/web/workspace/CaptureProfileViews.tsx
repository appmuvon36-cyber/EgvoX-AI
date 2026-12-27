'use client';
// Capture C3 — recording profiles (FR-C-91): a structured form over the profile document, publish-and-sign, new versions.
import React, { useCallback, useState } from 'react';
import { audioLabel, buildProfile, durationLabel, emptyProfileForm, profileToForm, toMilliseconds, type AdminProfile, type ProfileForm } from '@/lib/capture-admin';
import { ActionNotice, type CaptureAction, Checks, ConfirmDialog, Group, Labelled, muted, send, useCaptureAction, useT, when } from './capture-admin-ui';
import { card, input, LoadingBlock, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

type Editing = { id: string; isNew: boolean; form: ProfileForm };
const slug = '[a-z0-9]+(-[a-z0-9]+)*';

export const CaptureProfilesView: React.FC<{ profiles: AdminProfile[] | null; reload: () => Promise<void> }> = ({ profiles, reload }) => {
  const { t, locale } = useT(); const action = useCaptureAction(); const publishing = useCaptureAction();
  const [editing, setEditing] = useState<Editing | null>(null); const [confirm, setConfirm] = useState<AdminProfile | null>(null); const [open, setOpen] = useState('');
  const { clear } = publishing;
  const closeConfirm = useCallback(() => { setConfirm(null); clear(); }, [clear]);
  const start = (e: Editing) => { action.clear(); setEditing(e); };
  const newVersion = (p: AdminProfile) => { const versions = (profiles || []).filter((x) => x.profile.profile_key === p.profile.profile_key).map((x) => x.profile.version);
    start({ id: crypto.randomUUID(), isNew: true, form: { ...profileToForm(p.profile), version: String(Math.max(...versions) + 1) } }); };
  const save = async () => { if (!editing) return; const profile = buildProfile(editing.form, editing.id);
    const ok = await action.run(() => (editing.isNew ? send('POST', '/admin/capture/profiles', { profile }) : send('PUT', `/admin/capture/profiles/${editing.id}`, { profile })), t('Draft saved.', 'Draf disimpan.'));
    if (ok) { setEditing(null); await reload(); } };
  const publish = async () => { if (!confirm) return;
    if (await publishing.run(() => send('POST', `/admin/capture/profiles/${confirm.id}/publish`))) { setConfirm(null); await action.run(reload, t('Profile published.', 'Profil diterbitkan.')); } };
  return <section className={card + ' space-y-3'}>
    <div className="flex flex-wrap items-start justify-between gap-2"><div><h2 className="font-bold">{t('Recording profiles', 'Profil rekam')}</h2>
      <p className={muted}>{t('Video settings and phone limits, signed by the server when published.', 'Pengaturan video dan batas ponsel, ditandatangani server saat diterbitkan.')}</p></div>
      {!editing && profiles ? <button type="button" className={primaryBtn} onClick={() => start({ id: crypto.randomUUID(), isNew: true, form: emptyProfileForm() })}>{t('Create profile', 'Buat profil')}</button> : null}</div>
    {editing ? null : <ActionNotice action={action} />}
    {editing ? <ProfileEditor key={editing.id} editing={editing} action={action} onChange={(form) => setEditing({ ...editing, form })} onSave={() => void save()} onCancel={() => { action.clear(); setEditing(null); }} /> : null}
    {!profiles ? <LoadingBlock /> : !profiles.length ? <p className="text-sm text-[var(--egvox-text-muted)]">{t('No recording profiles yet', 'Belum ada profil rekam')}</p>
      : <div className="overflow-x-auto"><table className="w-full min-w-[640px] text-sm"><thead><tr className="text-left text-xs text-[var(--egvox-text-muted)]">
        {[t('Profile key', 'Kunci profil'), t('Version', 'Versi'), t('Video', 'Video'), 'Audio', 'Status', t('Published', 'Diterbitkan'), t('Actions', 'Aksi')].map((h) => <th key={h} scope="col" className="py-1 pr-3">{h}</th>)}</tr></thead>
        <tbody>{profiles.map((p) => { const { video } = p.profile; return <React.Fragment key={p.id}><tr className="border-t border-[var(--egvox-border-default)]">
          <th scope="row" className="py-2 pr-3 text-left font-semibold">{p.profile.profile_key}</th><td className="pr-3 tabular-nums">{p.profile.version}</td>
          <td className="pr-3 tabular-nums">{video.min_width} × {video.min_height}, {video.fps} fps</td><td className="pr-3">{audioLabel(video.audio, t)}</td><td className="pr-3"><StatusPill value={p.status} /></td><td className="pr-3">{when(p.published_at, locale)}</td>
          <td className="py-2"><div className="flex flex-wrap gap-2">
            <button type="button" className={secondaryBtn} aria-expanded={open === p.id} onClick={() => setOpen(open === p.id ? '' : p.id)}>{t('Details', 'Detail')}</button>
            {p.status === 'draft' ? <><button type="button" className={secondaryBtn} onClick={() => start({ id: p.id, isNew: false, form: profileToForm(p.profile) })}>{t('Edit', 'Ubah')}</button>
              <button type="button" className={secondaryBtn} onClick={() => setConfirm(p)}>{t('Publish and sign', 'Terbitkan dan tanda tangani')}</button></>
              : <button type="button" className={secondaryBtn} onClick={() => newVersion(p)}>{t('Create new version', 'Buat versi baru')}</button>}</div></td></tr>
          {open === p.id ? <tr><td colSpan={7} className="pb-3"><JsonPreview value={p.profile} />{p.sha256 ? <p className={muted + ' mt-1 break-all'}>SHA-256 {p.sha256} · {t('signing key', 'kunci tanda tangan')} {p.key_id}</p> : null}</td></tr> : null}</React.Fragment>; })}</tbody></table></div>}
    <ConfirmDialog open={Boolean(confirm)} title={t('Publish and sign', 'Terbitkan dan tanda tangani')} confirmLabel={t('Publish and sign', 'Terbitkan dan tanda tangani')} busy={publishing.busy} action={publishing}
      disabled={typeof confirm?.profile.video.audio !== 'string'} onClose={closeConfirm} onConfirm={() => void publish()}>
      {confirm ? <><p>{t(`Publish ${confirm.profile.profile_key} version ${confirm.profile.version}? It cannot be changed afterwards.`, `Terbitkan ${confirm.profile.profile_key} versi ${confirm.profile.version}? Setelah itu profil tidak dapat diubah.`)}</p>
        {typeof confirm.profile.video.audio !== 'string' ? <p className="font-semibold">{t('Choose on or off before you publish.', 'Pilih hidup atau mati sebelum menerbitkan.')} (Audio)</p> : null}</> : null}</ConfirmDialog>
  </section>;
};

const JsonPreview: React.FC<{ value: unknown }> = ({ value }) => <pre tabIndex={0} className="max-h-72 overflow-auto rounded-xl bg-[var(--egvox-bg-canvas)] p-3 text-xs">{JSON.stringify(value, null, 2)}</pre>;

const ProfileEditor: React.FC<{ editing: Editing; action: CaptureAction; onChange: (f: ProfileForm) => void; onSave: () => void; onCancel: () => void }> = ({ editing, action, onChange, onSave, onCancel }) => {
  const { t } = useT(); const f = editing.form; const [problems, setProblems] = useState<string[]>([]);
  const set = (patch: Partial<ProfileForm>) => { setProblems([]); onChange({ ...f, ...patch }); };
  const number = (key: keyof ProfileForm, props: React.InputHTMLAttributes<HTMLInputElement>) => <input type="number" inputMode="decimal" className={input} value={String(f[key])} onChange={(e) => set({ [key]: e.target.value })} {...props} />;
  const submit = (e: React.FormEvent) => { e.preventDefault();
    const shortest = toMilliseconds(f.min_minutes, f.min_seconds); const longest = toMilliseconds(f.max_minutes, f.max_seconds);
    const found = [f.codec.length ? '' : t('Choose at least one video codec.', 'Pilih minimal satu codec video.'), f.container.length ? '' : t('Choose at least one file format.', 'Pilih minimal satu format file.'),
      f.mounting.length ? '' : t('Choose at least one mounting.', 'Pilih minimal satu pemasangan.'),
      shortest >= 1 && longest >= shortest ? '' : t('Set both recording lengths. The longest cannot be shorter than the shortest.', 'Isi kedua durasi rekaman. Durasi terpanjang tidak boleh lebih pendek dari yang terpendek.'),
      new Set(f.objects.map((o) => o.trim())).size === f.objects.length ? '' : t('Each object key can be used once.', 'Setiap kunci objek hanya boleh dipakai sekali.')].filter(Boolean);
    setProblems(found); if (!found.length) onSave(); };
  const length = (label: string, m: 'min_minutes' | 'max_minutes', s: 'min_seconds' | 'max_seconds') => <fieldset className="min-w-0 text-xs"><legend className="font-semibold">{label}</legend>
    <div className="mt-1 grid grid-cols-2 gap-2"><Labelled label={t('Minutes', 'Menit')}>{number(m, { min: 0, step: 1 })}</Labelled><Labelled label={t('Seconds', 'Detik')}>{number(s, { min: 0, max: 59.999, step: 'any' })}</Labelled></div></fieldset>;
  return <form className="space-y-5 rounded-xl border border-[var(--egvox-border-default)] p-4" onSubmit={submit}>
    <Group title={t('Identity', 'Identitas')}><div className="grid gap-3 sm:grid-cols-2">
      <Labelled label={t('Profile key', 'Kunci profil')} hint={t('Lowercase letters, numbers and hyphens.', 'Huruf kecil, angka, dan tanda hubung.')}><input required minLength={3} maxLength={120} pattern={slug} className={input} value={f.profile_key} onChange={(e) => set({ profile_key: e.target.value })} /></Labelled>
      <Labelled label={t('Version', 'Versi')}>{number('version', { required: true, min: 1, max: 1000, step: 1 })}</Labelled></div></Group>
    <Group title="Video"><div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
      <Labelled label={t('Minimum width', 'Lebar minimum')} hint={t('Pixels', 'Piksel')}>{number('min_width', { required: true, min: 1, step: 1 })}</Labelled>
      <Labelled label={t('Minimum height', 'Tinggi minimum')} hint={t('Pixels', 'Piksel')}>{number('min_height', { required: true, min: 1, step: 1 })}</Labelled>
      <Labelled label={t('Orientation', 'Orientasi')}><select required className={input} value={f.orientation} onChange={(e) => set({ orientation: e.target.value })}><option value="">{t('Choose', 'Pilih')}</option><option value="landscape">{t('Landscape', 'Mendatar')}</option><option value="portrait">{t('Portrait', 'Tegak')}</option></select></Labelled>
      <Labelled label={t('Frame rate (fps)', 'Frame rate (fps)')}>{number('fps', { required: true, min: 1, max: 240, step: 1 })}</Labelled></div>
      <div className="grid gap-3 sm:grid-cols-2"><Checks label={t('Video codec', 'Codec video')} options={[['hevc', 'HEVC (H.265)'], ['h264', 'H.264']]} value={f.codec} onChange={(codec) => set({ codec })} />
        <Checks label={t('File format', 'Format file')} options={[['mp4', 'MP4'], ['mov', 'MOV']]} value={f.container} onChange={(container) => set({ container })} />
        {length(t('Shortest recording', 'Rekaman terpendek'), 'min_minutes', 'min_seconds')}{length(t('Longest recording', 'Rekaman terpanjang'), 'max_minutes', 'max_seconds')}</div></Group>
    <Group title="Audio"><Labelled label="Audio" className="sm:max-w-xs" hint={f.audio ? undefined : t('Choose on or off before you publish.', 'Pilih hidup atau mati sebelum menerbitkan.')}>
      <select className={input} value={f.audio} onChange={(e) => set({ audio: e.target.value as ProfileForm['audio'] })}><option value="">{t('Not decided', 'Belum diputuskan')}</option><option value="off">{t('Off', 'Mati')}</option><option value="on">{t('On', 'Hidup')}</option></select></Labelled></Group>
    <Group title={t('Sensors and mounting', 'Sensor dan pemasangan')}>
      <label className="flex min-h-8 items-center gap-2 text-xs"><input type="checkbox" checked={f.imu} onChange={(e) => set({ imu: e.target.checked })} />{t('Record motion sensor data', 'Rekam data sensor gerak')}</label>
      <Checks label={t('Mounting', 'Pemasangan')} value={f.mounting} onChange={(mounting) => set({ mounting })} options={[['head', t('Head', 'Kepala')], ['chest', t('Chest', 'Dada')], ['glasses', t('Glasses', 'Kacamata')], ['handheld', t('Handheld', 'Dipegang')], ['other', t('Other', 'Lainnya')]]} /></Group>
    <Group title={t('Limits before recording', 'Batas sebelum merekam')} hint={t('Leave empty to show the reading without blocking.', 'Kosongkan untuk menampilkan nilainya tanpa menahan.')}><div className="grid gap-3 sm:grid-cols-3">
      <Labelled label={t('Free storage (GB)', 'Penyimpanan kosong (GB)')}>{number('storage_gb', { min: 0.000000001, step: 'any' })}</Labelled><Labelled label={t('Battery (%)', 'Baterai (%)')}>{number('battery', { min: 1, max: 100, step: 1 })}</Labelled>
      <Labelled label={t('Highest phone temperature', 'Suhu ponsel tertinggi')}><select className={input} value={f.thermal} onChange={(e) => set({ thermal: e.target.value })}><option value="">{t('No limit', 'Tanpa batas')}</option><option value="nominal">{t('Normal', 'Normal')}</option><option value="fair">{t('Warm', 'Hangat')}</option><option value="serious">{t('Hot', 'Panas')}</option></select></Labelled></div></Group>
    <Group title={t('Required object keys', 'Kunci objek wajib')} hint={t('Object detection and voice guidance are not available yet.', 'Deteksi objek dan panduan suara belum tersedia.')}>
      {f.objects.map((key, i) => <div key={i} className="flex items-end gap-2"><Labelled className="min-w-0 flex-1 sm:max-w-sm" label={t(`Object key ${i + 1}`, `Kunci objek ${i + 1}`)}>
        <input required pattern="[a-z][a-z0-9_]{1,59}" title={t('Lowercase letters, numbers and underscores', 'Huruf kecil, angka, dan garis bawah')} className={input} value={key} onChange={(e) => set({ objects: f.objects.map((x, j) => (j === i ? e.target.value : x)) })} /></Labelled>
        <button type="button" className={secondaryBtn} aria-label={t(`Remove object key ${i + 1}`, `Hapus kunci objek ${i + 1}`)} onClick={() => set({ objects: f.objects.filter((_, j) => j !== i) })}>{t('Remove', 'Hapus')}</button></div>)}
      <button type="button" className={secondaryBtn} disabled={f.objects.length >= 50} onClick={() => set({ objects: [...f.objects, ''] })}>{t('Add object key', 'Tambah kunci objek')}</button></Group>
    <Group title="Upload"><Labelled label={t('Network for upload', 'Jaringan untuk upload')} className="sm:max-w-sm"><select required className={input} value={f.network} onChange={(e) => set({ network: e.target.value })}><option value="">{t('Choose', 'Pilih')}</option>
      <option value="wifi_only">{t('Wi-Fi only', 'Hanya Wi-Fi')}</option><option value="any_with_consent">{t('Any network, with contributor consent', 'Jaringan apa pun, dengan izin kontributor')}</option></select></Labelled></Group>
    <details><summary className="cursor-pointer text-xs font-semibold">{t('Preview the JSON document', 'Pratinjau dokumen JSON')}</summary><JsonPreview value={buildProfile(f, editing.id)} /></details>
    {problems.length ? <ul role="alert" className="list-disc space-y-1 rounded-xl border border-red-300 bg-red-50 p-3 pl-7 text-sm text-red-800">{problems.map((p) => <li key={p}>{p}</li>)}</ul> : null}
    <p className={muted}>{t('Recording length', 'Durasi rekaman')}: {durationLabel(toMilliseconds(f.min_minutes, f.min_seconds), t)} – {durationLabel(toMilliseconds(f.max_minutes, f.max_seconds), t)}</p>
    {/* Next to the button, so a refusal is seen at the end of this long form. */}
    <ActionNotice action={action} />
    <div className="flex flex-wrap gap-2"><button type="submit" className={primaryBtn} disabled={action.busy}>{t('Save draft', 'Simpan draf')}</button><button type="button" className={secondaryBtn} onClick={onCancel}>{t('Cancel', 'Batal')}</button></div>
  </form>;
};
