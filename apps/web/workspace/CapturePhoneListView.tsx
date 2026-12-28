'use client';
// Capture — list of phones that the app recognises and recommends (FR-C-07). It is advice: a phone outside the list may still record.
import React, { useState } from 'react';
import { buildPhone, phoneProblems, phoneToForm, type AdminPhoneModel, type PhoneForm } from '@/lib/capture-admin';
import { ActionNotice, Bilingual, Labelled, muted, PagedList, send, useCaptureAction, usePages, useT, when } from './capture-admin-ui';
import { card, input, primaryBtn, secondaryBtn } from './recruitment-ui';

export type PhoneDraft = { id: string | null; form: PhoneForm };

const PhoneEditor: React.FC<{ initial: PhoneDraft; onClose: () => void; onSaved: () => void }> = ({ initial, onClose, onSaved }) => {
  const { t } = useT(); const action = useCaptureAction(); const [f, setF] = useState(initial.form); const [problems, setProblems] = useState<string[]>([]);
  const change = (patch: Partial<PhoneForm>) => { setProblems([]); action.clear(); setF({ ...f, ...patch }); };
  const save = async () => { const found = phoneProblems(f, t); setProblems(found);
    if (!found.length && await action.run(() => send(initial.id ? 'PUT' : 'POST', '/admin/capture/phone-models' + (initial.id ? `/${initial.id}` : ''), buildPhone(f)))) onSaved(); };
  return <form className="space-y-4 rounded-xl border border-[var(--egvox-border-default)] p-4" onSubmit={(e) => { e.preventDefault(); void save(); }}>
    <h3 className="text-sm font-bold">{initial.id ? t('Edit phone', 'Ubah ponsel') : t('Add phone', 'Tambah ponsel')}</h3>
    <div className="grid gap-3 sm:grid-cols-3"><Labelled label={t('Platform', 'Platform')}><select required disabled={Boolean(initial.id)} className={input} value={f.platform} onChange={(e) => change({ platform: e.target.value as PhoneForm['platform'] })}><option value="">{t('Choose', 'Pilih')}</option><option value="android">Android</option><option value="ios">iOS</option></select></Labelled>
      <Labelled label={t('Brand', 'Merek')}><input required maxLength={60} className={input} value={f.brand} onChange={(e) => change({ brand: e.target.value })} /></Labelled>
      <Labelled label={t('Phone name', 'Nama ponsel')} hint={t('The name on the box, without the brand. Several names for one code: separate them with " / ".', 'Nama di kotaknya, tanpa merek. Beberapa nama untuk satu kode: pisahkan dengan " / ".')}><input required maxLength={120} className={input} value={f.name} onChange={(e) => change({ name: e.target.value })} /></Labelled></div>
    <Labelled label={t('Model codes, one per line', 'Kode model, satu per baris')} hint={t('One for each regional variant. Android: only the model, for example "SM-S921B"; remove the maker in front of it. iPhone: the whole code, for example "iPhone16,1".', 'Satu untuk tiap varian wilayah. Android: hanya modelnya, misalnya "SM-S921B"; hapus nama pabrikan di depannya. iPhone: kode utuh, misalnya "iPhone16,1".')}><textarea required rows={3} spellCheck={false} className={input} value={f.identifiers} onChange={(e) => change({ identifiers: e.target.value })} /></Labelled>
    <div className="grid gap-3 sm:grid-cols-2"><Labelled label={t('Advice', 'Saran')}><select required className={input} value={f.recommendation} onChange={(e) => change({ recommendation: e.target.value as PhoneForm['recommendation'] })}><option value="">{t('Choose', 'Pilih')}</option><option value="recommended">{t('Recommended', 'Disarankan')}</option><option value="known">{t('Recognised by name only', 'Hanya dikenali namanya')}</option></select></Labelled>
      <Labelled label={t('Status', 'Status')} hint={t('Only active phones reach the app, as soon as you save.', 'Hanya ponsel aktif yang tampil di aplikasi, langsung setelah disimpan.')}><select className={input} value={f.status} onChange={(e) => change({ status: e.target.value as PhoneForm['status'] })}><option value="draft">{t('Draft', 'Draf')}</option><option value="active">{t('Active', 'Aktif')}</option><option value="retired">{t('Retired', 'Tidak dipakai lagi')}</option></select></Labelled></div>
    <Bilingual optional multiline label={t('Camera note, optional', 'Catatan kamera, opsional')} value={f.camera_note} onChange={(camera_note) => change({ camera_note })} />
    <div className="grid gap-3 sm:grid-cols-2"><Labelled label={t('Specification link', 'Tautan spesifikasi')} hint={t('Needed for a recommended phone. Use the page of the maker.', 'Wajib untuk ponsel yang disarankan. Pakai halaman pembuatnya.')}><input type="url" pattern="https://.*" placeholder="https://" minLength={12} maxLength={500} required={f.recommendation === 'recommended'} className={input} value={f.source_url} onChange={(e) => change({ source_url: e.target.value })} /></Labelled>
      <Labelled label={t('Test report', 'Laporan uji')} hint={t('Only when our team tested a physical phone. The app then calls it tested.', 'Isi hanya bila tim sudah menguji ponsel fisiknya. Aplikasi lalu menyebutnya teruji.')}><input minLength={3} maxLength={200} className={input} value={f.test_report} onChange={(e) => change({ test_report: e.target.value })} /></Labelled></div>
    {problems.length ? <ul role="alert" className="list-disc space-y-1 pl-5 text-xs text-[var(--egvox-danger)]">{problems.map((x) => <li key={x}>{x}</li>)}</ul> : null}<ActionNotice action={action} />
    <div className="flex flex-wrap gap-2"><button className={primaryBtn} disabled={action.busy}>{t('Save', 'Simpan')}</button><button type="button" className={secondaryBtn} disabled={action.busy} onClick={onClose}>{t('Cancel', 'Batal')}</button></div></form>;
};

export const CapturePhoneListView: React.FC<{ draft: PhoneDraft | null; setDraft: (next: PhoneDraft | null) => void }> = ({ draft, setDraft }) => {
  const { t, locale } = useT(); const pages = usePages<AdminPhoneModel>('/admin/capture/phone-models');
  const status = { draft: t('Draft', 'Draf'), active: t('Active', 'Aktif'), retired: t('Retired', 'Tidak dipakai lagi') };
  return <section className={card + ' space-y-3'}><div className="flex flex-wrap items-start justify-between gap-3"><div className="w-full min-w-0 sm:w-auto sm:flex-1"><h2 className="font-bold">{t('Phone list', 'Daftar ponsel')}</h2>
    <p className={muted}>{t('Phones that the app recognises and recommends. This is advice: a phone outside the list may still record when its camera meets the profile.', 'Ponsel yang dikenali dan disarankan aplikasi. Ini saran: ponsel di luar daftar tetap boleh merekam bila kameranya memenuhi profil.')}</p></div>
    {draft ? null : <button type="button" className={primaryBtn} onClick={() => setDraft({ id: null, form: phoneToForm() })}>{t('Add phone', 'Tambah ponsel')}</button>}</div>
    {draft ? <PhoneEditor key={draft.id || 'new'} initial={draft} onClose={() => setDraft(null)} onSaved={() => { setDraft(null); void pages.action.run(pages.load, t('Phone saved.', 'Ponsel disimpan.')); }} /> : null}
    <PagedList pages={pages} empty={t('No phones on the list yet', 'Belum ada ponsel di daftar')} render={(m) => { const name = `${m.brand} ${m.name}`; return <li key={m.id} className="flex flex-wrap items-start justify-between gap-3 py-3"><div className="min-w-0 flex-1 space-y-1 [overflow-wrap:anywhere]">
      <p className="font-semibold">{name} · {m.platform === 'ios' ? 'iOS' : 'Android'} · {status[m.status]}</p>
      <p className="text-xs">{m.recommendation === 'recommended' ? t('Recommended', 'Disarankan') : t('Recognised by name only', 'Hanya dikenali namanya')} · {m.test_report ? `${t('Tested', 'Teruji')}: ${m.test_report}` : t('Not tested by our team', 'Belum diuji tim')}</p>
      {m.camera_note ? <p className="text-xs">{t(m.camera_note.en, m.camera_note.id)}</p> : null}
      <p className={muted}>{t('Model codes', 'Kode model')}: {m.identifiers.join(' · ')}</p>
      <p className={muted}>{m.source_url ? <><a className="underline" href={m.source_url} target="_blank" rel="noopener noreferrer">{t('Specification', 'Spesifikasi')}</a> · </> : null}{t('Changed', 'Diubah')} {when(m.updated_at, locale)}</p></div>
      <button type="button" className={secondaryBtn} disabled={Boolean(draft)} aria-label={t(`Edit ${name}`, `Ubah ${name}`)} onClick={() => setDraft({ id: m.id, form: phoneToForm(m) })}>{t('Edit', 'Ubah')}</button></li>; }} /></section>;
};
