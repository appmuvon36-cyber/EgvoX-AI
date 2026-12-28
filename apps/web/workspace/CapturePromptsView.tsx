'use client';
// Capture C7 — versioned guidance texts (FR-C-93). Publishing approves the English and Indonesian texts; voice guidance itself stays off (OD-C6).
import React, { useCallback, useState } from 'react';
import { buildCatalog, catalogProblems, emptyPrompt, PROMPT_PRIORITIES, PROMPT_TRIGGERS, withTrigger, type AdminPromptCatalog, type Prompt } from '@/lib/capture-admin';
import { ActionNotice, Bilingual, Checks, ConfirmDialog, Labelled, muted, PagedList, send, useCaptureAction, usePages, useT, when } from './capture-admin-ui';
import { card, input, primaryBtn, secondaryBtn } from './recruitment-ui';

type Draft = { id: string | null; newId: string; version: string; prompts: Prompt[] };

const CatalogEditor: React.FC<{ initial: Draft; onClose: () => void; onSaved: () => void }> = ({ initial, onClose, onSaved }) => {
  const { t } = useT(); const action = useCaptureAction(); const [draft, setDraft] = useState(initial); const [problems, setProblems] = useState<string[]>([]);
  const change = (patch: Partial<Draft>) => { setProblems([]); action.clear(); setDraft({ ...draft, ...patch }); };
  const edit = (n: number, next: Prompt) => change({ prompts: draft.prompts.map((p, i) => (i === n ? next : p)) });
  const save = async () => { const catalog = buildCatalog(draft.prompts, draft.version, draft.id || draft.newId); const found = catalogProblems(catalog, t); setProblems(found);
    if (!found.length && await action.run(() => send(draft.id ? 'PUT' : 'POST', '/admin/capture/prompt-catalogs' + (draft.id ? `/${draft.id}` : ''), { catalog }))) onSaved(); };
  const choices = (labels: Record<string, [string, string]>) => Object.entries(labels).map(([key, label]) => <option key={key} value={key}>{t(...label)}</option>);
  return <form className="space-y-4 rounded-xl border border-[var(--egvox-border-default)] p-4" onSubmit={(e) => { e.preventDefault(); void save(); }}>
    <h3 className="text-sm font-bold">{draft.id ? t('Edit draft texts', 'Ubah draf teks') : t('New draft texts', 'Draf teks baru')}</h3>
    <Labelled label={t('Version', 'Versi')} className="w-full sm:w-40"><input type="number" required min={1} step={1} className={input} value={draft.version} onChange={(e) => change({ version: e.target.value })} /></Labelled>
    <ol className="space-y-4">{draft.prompts.map((p, n) => <li key={n}><fieldset className="min-w-0 space-y-3 border-t border-[var(--egvox-border-default)] pt-3"><legend className="float-left text-xs font-bold">{t('Text', 'Teks')} {n + 1}</legend>
      <div className="clear-both grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Labelled label={t('Shown when', 'Muncul saat')}><select required className={input} value={p.trigger} onChange={(e) => edit(n, withTrigger(p, e.target.value))}><option value="">{t('Choose', 'Pilih')}</option>{choices(PROMPT_TRIGGERS)}</select></Labelled>
        <Labelled label={t('Priority', 'Prioritas')}><select required className={input} value={p.priority} onChange={(e) => edit(n, { ...p, priority: e.target.value })}><option value="">{t('Choose', 'Pilih')}</option>{choices(PROMPT_PRIORITIES)}</select></Labelled>
        <Labelled label={t('Text key', 'Kunci teks')}><input required maxLength={60} className={input} value={p.key} onChange={(e) => edit(n, { ...p, key: e.target.value })} /></Labelled>
        <Labelled label={t('Cooldown key', 'Kunci jeda')} hint={t('The profile sets the time between repeats.', 'Jeda antar-pengulangan diatur di profil.')}><input required maxLength={60} className={input} value={p.cooldown_key} onChange={(e) => edit(n, { ...p, cooldown_key: e.target.value })} /></Labelled></div>
      <Bilingual label={t('Text, at most 6 words', 'Teks, paling banyak 6 kata')} value={p.text} onChange={(text) => edit(n, { ...p, text })} />
      <div className="flex flex-wrap items-end justify-between gap-3"><Checks label={t('Besides the screen, also use', 'Selain di layar, juga lewat')} options={[['voice', t('Voice', 'Suara')], ['haptic', t('Vibration', 'Getaran')]]} value={[...(p.channels.voice ? ['voice'] : []), ...(p.channels.haptic ? ['haptic'] : [])]}
        onChange={(x) => edit(n, { ...p, channels: { voice: x.includes('voice'), visual: true, haptic: x.includes('haptic') } })} />
        <button type="button" className={secondaryBtn} disabled={draft.prompts.length === 1} aria-label={t(`Remove text ${n + 1}`, `Hapus teks ${n + 1}`)} onClick={() => change({ prompts: draft.prompts.filter((_, i) => i !== n) })}>{t('Remove', 'Hapus')}</button></div></fieldset></li>)}</ol>
    <button type="button" className={secondaryBtn} disabled={draft.prompts.length >= 100} onClick={() => change({ prompts: [...draft.prompts, emptyPrompt()] })}>{t('Add text', 'Tambah teks')}</button>
    {problems.length ? <ul role="alert" className="list-disc space-y-1 pl-5 text-xs text-[var(--egvox-danger)]">{problems.map((x) => <li key={x}>{x}</li>)}</ul> : null}<ActionNotice action={action} />
    <div className="flex flex-wrap gap-2"><button className={primaryBtn} disabled={action.busy}>{t('Save draft', 'Simpan draf')}</button><button type="button" className={secondaryBtn} disabled={action.busy} onClick={onClose}>{t('Cancel', 'Batal')}</button></div></form>;
};

export const CapturePromptsView: React.FC = () => {
  const { t, locale } = useT(); const pages = usePages<AdminPromptCatalog>('/admin/capture/prompt-catalogs'); const dialog = useCaptureAction(); const { clear } = dialog;
  const [draft, setDraft] = useState<Draft | null>(null); const [confirm, setConfirm] = useState<AdminPromptCatalog | null>(null); const close = useCallback(() => { setConfirm(null); clear(); }, [clear]);
  const start = (prompts: Prompt[]) => setDraft({ id: null, newId: crypto.randomUUID(), version: String(Math.max(0, ...(pages.items || []).map((c) => c.catalog.version)) + 1), prompts });
  const publish = async () => { if (!confirm || !await dialog.run(() => send('POST', `/admin/capture/prompt-catalogs/${confirm.id}/publish`))) return;
    close(); await pages.action.run(pages.load, t('Texts published.', 'Teks diterbitkan.')); };
  const texts = (c: AdminPromptCatalog) => <ul className="space-y-2 border-l-2 border-[var(--egvox-border-default)] pl-3">{c.catalog.prompts.map((p) => <li key={p.key} className="text-xs [overflow-wrap:anywhere]">
    <p><span lang="en">{p.text.en}</span> · <span lang="id">{p.text.id}</span></p><p className="text-[var(--egvox-text-muted)]">{PROMPT_TRIGGERS[p.trigger] ? t(...PROMPT_TRIGGERS[p.trigger]) : p.trigger} · {t('Priority', 'Prioritas')} {PROMPT_PRIORITIES[p.priority] ? t(...PROMPT_PRIORITIES[p.priority]).toLowerCase() : p.priority} · {[t('screen', 'layar'), ...(p.channels.voice ? [t('voice', 'suara')] : []), ...(p.channels.haptic ? [t('vibration', 'getaran')] : [])].join(', ')}</p></li>)}</ul>;
  return <section className={card + ' space-y-3'}><div className="flex flex-wrap items-start justify-between gap-3"><div className="w-full min-w-0 sm:w-auto sm:flex-1"><h2 className="font-bold">{t('Guidance texts', 'Teks panduan')}</h2>
    <p className={muted}>{t('Short instructions the app can give during a recording. Voice guidance stays off until the audio policy is decided.', 'Petunjuk singkat yang dapat diberikan aplikasi saat merekam. Panduan suara tetap mati sampai kebijakan audio diputuskan.')}</p></div>
    {draft ? null : <button type="button" className={primaryBtn} disabled={!pages.items} onClick={() => start([emptyPrompt()])}>{t('Create draft texts', 'Buat draf teks')}</button>}</div>
    {draft ? <CatalogEditor key={draft.id || draft.newId} initial={draft} onClose={() => setDraft(null)} onSaved={() => { setDraft(null); void pages.action.run(pages.load, t('Draft saved.', 'Draf disimpan.')); }} /> : null}
    <PagedList pages={pages} empty={t('No guidance texts yet', 'Belum ada teks panduan')} render={(c) => { const v = c.catalog.version; return <li key={c.id} className="space-y-3 py-3"><div className="flex flex-wrap items-start justify-between gap-3"><div className="w-full min-w-0 sm:w-auto sm:flex-1 [overflow-wrap:anywhere]">
      <p className="font-semibold">{t('Version', 'Versi')} {v} · {c.status === 'published' ? t('Published', 'Terbit') : t('Draft', 'Draf')}</p><p className={muted}>ID {c.id}{c.published_at ? ` · ${when(c.published_at, locale)}` : ''}</p></div>
      <div className="flex flex-wrap gap-2">{c.status === 'draft' ? <><button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`Edit version ${v}`, `Ubah versi ${v}`)} onClick={() => setDraft({ id: c.id, newId: c.id, version: String(v), prompts: c.catalog.prompts })}>{t('Edit', 'Ubah')}</button>
        <button type="button" className={primaryBtn} disabled={Boolean(draft)} aria-label={t(`Publish version ${v}`, `Terbitkan versi ${v}`)} onClick={() => setConfirm(c)}>{t('Publish', 'Terbitkan')}</button></>
        : <button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`New version from version ${v}`, `Versi baru dari versi ${v}`)} onClick={() => start(c.catalog.prompts)}>{t('New version', 'Versi baru')}</button>}</div></div>{texts(c)}</li>; }} />
    <ConfirmDialog open={Boolean(confirm)} title={t('Publish texts', 'Terbitkan teks')} confirmLabel={t('Approve and publish', 'Setujui dan terbitkan')} busy={dialog.busy} action={dialog} onClose={close} onConfirm={() => void publish()}>
      <p>{t('Publishing approves these texts in both languages. They can no longer be changed.', 'Dengan menerbitkan, Anda menyetujui teks ini dalam kedua bahasa. Setelah itu teks tidak dapat diubah lagi.')}</p>{confirm ? <div className="max-h-72 overflow-y-auto">{texts(confirm)}</div> : null}</ConfirmDialog></section>;
};
