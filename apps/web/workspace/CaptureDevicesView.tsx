'use client';
// Capture — registered phones (FR-C-95): list, risk signals, and revocation with an audited reason.
import React, { useCallback, useState } from 'react';
import { integrityLabel, type AdminDevice } from '@/lib/capture-admin';
import { ConfirmDialog, muted, PagedList, ReasonField, send, useCaptureAction, usePages, useT, when } from './capture-admin-ui';
import { card, secondaryBtn } from './recruitment-ui';

/** The listed name, or what the phone reported. */
const nameOf = (d: AdminDevice) => (d.phone_model ? `${d.phone_model.brand} ${d.phone_model.name}` : d.model);

export const CaptureDevicesView: React.FC<{ onAdd?: (d: AdminDevice) => void }> = ({ onAdd }) => {
  const { t, locale } = useT(); const pages = usePages<AdminDevice>('/admin/capture/devices'); const dialog = useCaptureAction(); const { clear } = dialog;
  const [confirm, setConfirm] = useState<AdminDevice | null>(null); const [reason, setReason] = useState('');
  const close = useCallback(() => { setConfirm(null); setReason(''); clear(); }, [clear]);
  const revoke = async () => { if (!confirm) return;
    let next: AdminDevice | null = null;
    if (!await dialog.run(async () => { next = await send<AdminDevice>('POST', `/admin/capture/devices/${confirm.id}/revoke`, { reason: reason.trim() }); })) return;
    close(); await pages.action.run(async () => pages.replace((x) => (next && x.id === next.id ? next : x)), t('Phone revoked.', 'Ponsel dicabut.')); };
  return <section className={card + ' space-y-3'}>
    <div><h2 className="font-bold">{t('Registered phones', 'Ponsel terdaftar')}</h2>
      <p className={muted}>{t('Phones registered in the EgvoX Capture app. A signal is a reason to look closer, not proof of misuse.', 'Ponsel yang terdaftar di aplikasi EgvoX Capture. Sinyal adalah alasan untuk memeriksa, bukan bukti penyalahgunaan.')}</p></div>
    <PagedList pages={pages} empty={t('No phones registered yet', 'Belum ada ponsel terdaftar')} render={(d) => {
      const signals = [d.integrity.status === 'failed' ? t('App integrity check failed', 'Pemeriksaan keaslian aplikasi gagal') : '',
        d.review_required ? t('Another phone of this account was revoked before', 'Ponsel lain milik akun ini pernah dicabut') : ''].filter(Boolean);
      return <li key={d.id} className="flex flex-wrap items-start justify-between gap-3 py-3"><div className="w-full min-w-0 space-y-1 sm:w-auto sm:flex-1 [overflow-wrap:anywhere]">
        <p className="font-semibold">{nameOf(d)} · {d.platform === 'ios' ? 'iOS' : 'Android'} {d.os_version}{d.revoked_at ? ` · ${t('Revoked', 'Dicabut')}` : ''}</p>
        {d.phone_model ? <p className={muted}>{t('Model code', 'Kode model')} {d.model}</p> : d.phone_model === null ? <p className={muted}>{t('Not on the phone list', 'Belum ada di daftar ponsel')}</p> : null}
        <p className={muted}>{t('Account', 'Akun')} {d.user_id}</p>
        <p className={muted}>{t('App', 'Aplikasi')} {d.app_version} · {t('Integrity', 'Keaslian')}: {integrityLabel(d.integrity.status, t)}</p>
        <p className={muted}>{t('Registered', 'Terdaftar')} {when(d.registered_at, locale)} · {t('Last seen', 'Terakhir aktif')} {when(d.last_seen_at, locale)}</p>
        {signals.map((s) => <p key={s} className="text-xs font-semibold text-[var(--egvox-warning)]">{s}</p>)}
        {d.revoked_at ? <p className="text-xs">{t('Revoked', 'Dicabut')} {when(d.revoked_at, locale)}{d.revoke_reason ? `: ${d.revoke_reason}` : ''}</p> : null}</div>
        <div className="flex flex-wrap gap-2">{d.phone_model === null && onAdd ? <button type="button" className={secondaryBtn} aria-label={t(`Add ${d.model} to the phone list`, `Tambahkan ${d.model} ke daftar ponsel`)} onClick={() => onAdd(d)}>{t('Add to list', 'Tambah ke daftar')}</button> : null}
        {d.revoked_at ? null : <button type="button" className={secondaryBtn} aria-label={t(`Revoke ${nameOf(d)} ${d.id.slice(0, 8)}`, `Cabut ${nameOf(d)} ${d.id.slice(0, 8)}`)} onClick={() => setConfirm(d)}>{t('Revoke', 'Cabut')}</button>}</div></li>; }} />
    <ConfirmDialog danger open={Boolean(confirm)} title={t('Revoke phone', 'Cabut ponsel')} confirmLabel={t('Revoke phone', 'Cabut ponsel')} busy={dialog.busy} disabled={reason.trim().length < 5} action={dialog} onClose={close} onConfirm={() => void revoke()}>
      <p>{t(`Revoke ${confirm ? nameOf(confirm) : ''}? The app on this phone is signed out. The contributor can sign in again and register the phone as new; that registration is flagged. This does not block the account. This cannot be undone.`,
        `Cabut ${confirm ? nameOf(confirm) : ''}? Aplikasi di ponsel ini keluar dari akun. Kontributor dapat masuk lagi dan mendaftarkannya sebagai ponsel baru; pendaftaran itu diberi tanda. Akunnya tidak diblokir. Tindakan ini tidak dapat dibatalkan.`)}</p>
      {confirm ? <p className={muted + ' [overflow-wrap:anywhere]'}>{confirm.phone_model ? <>{t('Model code', 'Kode model')} {confirm.model}<br /></> : null}{t('Account', 'Akun')} {confirm.user_id}<br />{t('Registered', 'Terdaftar')} {when(confirm.registered_at, locale)}</p> : null}
      <ReasonField min={5} value={reason} onChange={setReason} /></ConfirmDialog>
  </section>;
};
