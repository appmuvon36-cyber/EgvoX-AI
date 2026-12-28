'use client';
// Phase 19 — Global operations configuration for Super Admins (with recent MFA), in the existing Web PWA visual language:
// languages, countries (onboarding, billing region, address format, registration identifier), the payment provider country
// capability matrix, international delivery rules and versioned legal documents. FastAPI and the database enforce every rule.
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import type { AddressField, CountryConfig } from '@/lib/global-config';
import { ConfirmDialog } from './capture-admin-ui';
import { card, input, LoadingBlock, Notice, primaryBtn, secondaryBtn, StatusPill } from './recruitment-ui';

const useT = () => { const { locale } = useAppState(); const id = locale === 'id'; const t = useMemo(() => (en: string, idn: string) => (id ? idn : en), [id]); return { id, locale, t }; };
const errorText = (e: unknown, fallback: string) => (e instanceof Error ? e.message : fallback);
const send = <T,>(method: string, path: string, body?: unknown) => egvoxApi<T>(path, { method, body: body === undefined ? undefined : JSON.stringify(body) });
const FIELDS: AddressField[] = ['line1', 'line2', 'district', 'city', 'region', 'postal_code'];

type Locale = { code: string; english_name: string; native_name: string; direction: 'ltr' | 'rtl'; fallback_locale: string | null; status: string; translation_status: string;
  api_catalogue?: { messages?: number; templates?: number; source?: boolean } };
type Capability = { id: string; provider: string; country_code: string; currency: string; capability: string; status: string; min_minor: number | null; max_minor: number | null;
  note: string | null; provider_configured: boolean };
type Rule = { country_code: string; status: string; note: string | null; updated_at: string };
type Doc = { id: string; document_kind: string; country_code: string; locale: string; version: string; title: string; status: string; body_length: number; published_at: string | null };
type Config = { locales: Locale[]; countries: CountryConfig[]; provider_capabilities: Capability[]; delivery_rules: Rule[]; legal_documents: Doc[] };

const emptyCountry = (): CountryConfig => ({ country_code: '', name_en: '', name_id: '', onboarding_status: 'open', payment_region: 'international', billing_available: true,
  default_locale: 'en', default_timezone: 'UTC', address_format: { fields: ['line1', 'line2', 'city', 'region', 'postal_code'], required: ['line1', 'city'], postal_code_pattern: null, labels: {} },
  registration_label_en: 'Company registration number', registration_label_id: 'Nomor registrasi perusahaan', registration_pattern: null });

export const GlobalOperationsAdmin: React.FC = () => {
  const { t } = useT();
  const [c, setC] = useState<Config | null>(null); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const load = useCallback(async () => setC(await egvoxApi<Config>('/admin/global/configuration')), []);
  useEffect(() => { let active = true; void (async () => { try { if (active) await load(); } catch (e) { if (active) setError(errorText(e, t('Unable to load global configuration', 'Tidak dapat memuat konfigurasi global'))); } })(); return () => { active = false; }; }, [load, t]);
  const act = async (fn: () => Promise<unknown>, ok: string) => { setBusy(true); setError(''); setNotice('');
    try { await fn(); setNotice(ok); await load(); return true; } catch (e) { setError(errorText(e, t('The change was rejected', 'Perubahan ditolak'))); return false; } finally { setBusy(false); } };
  if (!c) return error ? <section className={card}><Notice error={error} /></section> : <LoadingBlock />;
  return <div className="space-y-4">
    <section className={card}><h2 className="font-bold">{t('Global operations', 'Operasi global')}</h2>
      <p className="text-xs text-[var(--egvox-text-muted)]">{t('Countries, languages, payment provider availability, delivery destinations and legal documents are configuration. Changes take effect immediately, are enforced by the server and are recorded in the audit log.',
        'Negara, bahasa, ketersediaan penyedia pembayaran, tujuan pengiriman, dan dokumen legal adalah konfigurasi. Perubahan langsung berlaku, ditegakkan oleh server, dan tercatat di log audit.')}</p>
      <Notice error={error} notice={notice} /></section>
    <LocalesSection items={c.locales} busy={busy} act={act} />
    <CountriesSection items={c.countries} locales={c.locales} busy={busy} act={act} />
    <CapabilitiesSection items={c.provider_capabilities} busy={busy} act={act} />
    <DeliveryRulesSection items={c.delivery_rules} busy={busy} act={act} />
    <LegalSection items={c.legal_documents} locales={c.locales} busy={busy} act={act} />
  </div>;
};

/** Resolves to true when the change was saved. */
type Act = (fn: () => Promise<unknown>, ok: string) => Promise<boolean>;

const LocalesSection: React.FC<{ items: Locale[]; busy: boolean; act: Act }> = ({ items, busy, act }) => {
  const { t } = useT();
  const [draft, setDraft] = useState({ code: '', english_name: '', native_name: '', direction: 'ltr', fallback_locale: 'en' });
  const save = (l: Locale, patch: Partial<Locale>) => act(() => send('PUT', `/admin/global/locales/${l.code}`, { english_name: l.english_name, native_name: l.native_name, direction: l.direction,
    fallback_locale: l.fallback_locale, status: l.status, translation_status: l.translation_status, ...patch }), t('Language updated.', 'Bahasa diperbarui.'));
  return <section className={card}><h3 className="font-bold">{t('Languages', 'Bahasa')}</h3>
    <div className="mt-2 overflow-x-auto"><table className="w-full text-sm"><thead><tr className="text-left text-xs text-[var(--egvox-text-muted)]"><th className="py-1">{t('Code', 'Kode')}</th><th>{t('Name', 'Nama')}</th><th>{t('Direction', 'Arah')}</th>
      <th>{t('Translation', 'Terjemahan')}</th><th>{t('API messages', 'Pesan API')}</th><th>{t('Status', 'Status')}</th></tr></thead>
      <tbody>{items.map((l) => <tr key={l.code} className="border-t"><td className="py-2 font-mono">{l.code}</td><td>{l.native_name} <span className="text-xs text-[var(--egvox-text-muted)]">({l.english_name})</span></td><td>{l.direction}</td>
        <td><select className={input} value={l.translation_status} disabled={busy} onChange={(e) => void save(l, { translation_status: e.target.value })}>{['complete', 'partial', 'not_started'].map((s) => <option key={s} value={s}>{s}</option>)}</select></td>
        <td className="text-xs">{l.api_catalogue?.source ? t('source language', 'bahasa sumber') : `${l.api_catalogue?.messages ?? 0} + ${l.api_catalogue?.templates ?? 0}`}</td>
        <td><button className={secondaryBtn} disabled={busy || l.code === 'en'} onClick={() => void save(l, { status: l.status === 'active' ? 'inactive' : 'active' })}><StatusPill value={l.status} /></button></td></tr>)}</tbody></table></div>
    <form className="mt-3 grid gap-2 sm:grid-cols-6" onSubmit={(e) => { e.preventDefault(); void act(() => send('PUT', `/admin/global/locales/${draft.code}`, { ...draft, status: 'inactive', translation_status: 'not_started' }), t('Language prepared (inactive).', 'Bahasa disiapkan (nonaktif).')); }}>
      <input className={input} placeholder="fr" value={draft.code} onChange={(e) => setDraft({ ...draft, code: e.target.value.trim() })} />
      <input className={input} placeholder={t('English name', 'Nama Inggris')} value={draft.english_name} onChange={(e) => setDraft({ ...draft, english_name: e.target.value })} />
      <input className={input} placeholder={t('Native name', 'Nama asli')} value={draft.native_name} onChange={(e) => setDraft({ ...draft, native_name: e.target.value })} />
      <select className={input} value={draft.direction} onChange={(e) => setDraft({ ...draft, direction: e.target.value })}><option value="ltr">LTR</option><option value="rtl">RTL</option></select>
      <input className={input} placeholder={t('Fallback', 'Cadangan')} value={draft.fallback_locale} onChange={(e) => setDraft({ ...draft, fallback_locale: e.target.value.trim() })} />
      <button type="submit" className={secondaryBtn} disabled={busy || !/^[a-z]{2}(-[A-Z]{2})?$/.test(draft.code) || draft.english_name.length < 2 || draft.native_name.length < 2}>{t('Add language', 'Tambah bahasa')}</button></form>
    <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">{t('A new language is offered to users only once it is active; interface and API translations are added before activation.', 'Bahasa baru ditawarkan ke pengguna hanya setelah aktif; terjemahan antarmuka dan API ditambahkan sebelum aktivasi.')}</p></section>;
};

const CountriesSection: React.FC<{ items: CountryConfig[]; locales: Locale[]; busy: boolean; act: Act }> = ({ items, locales, busy, act }) => {
  const { t, locale } = useT();
  const [edit, setEdit] = useState<CountryConfig | null>(null); const [confirmClear, setConfirmClear] = useState(false);
  const closeConfirm = useCallback(() => setConfirmClear(false), []);
  const hasCaptureAge = items.some((c) => c.capture_minimum_age !== undefined);
  const savedAge = items.find((c) => c.country_code === edit?.country_code)?.capture_minimum_age ?? null; const age = edit?.capture_minimum_age ?? null;
  const toggle = (list: AddressField[], f: AddressField) => (list.includes(f) ? list.filter((x) => x !== f) : [...list, f]);
  const save = (cleared = false) => { if (!edit) return; if (savedAge !== null && age === null && !cleared) { setConfirmClear(true); return; } setConfirmClear(false); const { country_code, name_en, name_id, onboarding_status, payment_region, default_locale, default_timezone, address_format, registration_label_en, registration_label_id, registration_pattern } = edit;
    void act(() => send('PUT', `/admin/global/countries/${country_code}`, { name_en, name_id, onboarding_status, payment_region, default_locale, default_timezone,
      address_format: { ...address_format, fields: FIELDS.filter((f) => address_format.fields.includes(f)), required: FIELDS.filter((f) => address_format.required.includes(f) && address_format.fields.includes(f)),
        postal_code_pattern: address_format.postal_code_pattern || null }, registration_label_en, registration_label_id, registration_pattern: registration_pattern || null,
        ...(age !== savedAge ? { capture_minimum_age: age } : {}) }), t('Country saved.', 'Negara disimpan.')).then((saved) => { if (saved) setEdit(null); }); };
  return <section className={card}><div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-bold">{t('Countries', 'Negara')}</h3>
    <button className={secondaryBtn} onClick={() => setEdit(emptyCountry())}>{t('Add country', 'Tambah negara')}</button></div>
    <ul className="mt-2 divide-y text-sm">{items.map((c) => <li key={c.country_code} className="flex flex-wrap items-center justify-between gap-2 py-2">
      <span><b className="font-mono">{c.country_code}</b> · {locale === 'id' ? c.name_id : c.name_en}
        <span className="block text-xs text-[var(--egvox-text-muted)]">{c.payment_region ? `${t('billing', 'penagihan')}: ${c.payment_region}` : t('billing unavailable', 'penagihan tidak tersedia')} · {c.default_locale} · {c.default_timezone} · v{c.config_version}{c.capture_minimum_age === undefined || c.country_code === 'ZZ' ? '' : ` · ${c.capture_minimum_age === null ? t('Capture age: not set', 'Usia Capture: belum diisi') : t(`Capture age: ${c.capture_minimum_age}`, `Usia Capture: ${c.capture_minimum_age}`)}`}</span></span>
      <span className="flex items-center gap-2"><StatusPill value={c.onboarding_status} /><button className={secondaryBtn} onClick={() => setEdit(JSON.parse(JSON.stringify(c)))}>{t('Edit', 'Ubah')}</button></span></li>)}</ul>
    <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{t('ZZ is the default for every country without its own entry. Changing a billing region affects new billing profiles only; existing profiles stay immutable.', 'ZZ adalah default untuk setiap negara tanpa entri sendiri. Perubahan region penagihan hanya berlaku untuk profil penagihan baru; profil yang ada tidak berubah.')}</p>
    {edit ? <div className="mt-4 grid gap-3 rounded-xl border p-4 text-sm sm:grid-cols-2">
      <label className="text-xs">{t('ISO code', 'Kode ISO')}<input className={input} value={edit.country_code} disabled={items.some((c) => c.country_code === edit.country_code) && edit.country_code.length === 2} onChange={(e) => setEdit({ ...edit, country_code: e.target.value.replace(/[^a-zA-Z]/g, '').slice(0, 2).toUpperCase() })} /></label>
      <label className="text-xs">{t('Onboarding', 'Pendaftaran')}<select className={input} value={edit.onboarding_status} onChange={(e) => setEdit({ ...edit, onboarding_status: e.target.value as 'open' | 'closed' })}><option value="open">open</option><option value="closed">closed</option></select></label>
      <label className="text-xs">{t('Name (English)', 'Nama (Inggris)')}<input className={input} value={edit.name_en} onChange={(e) => setEdit({ ...edit, name_en: e.target.value })} /></label>
      <label className="text-xs">{t('Name (Indonesian)', 'Nama (Indonesia)')}<input className={input} value={edit.name_id} onChange={(e) => setEdit({ ...edit, name_id: e.target.value })} /></label>
      <label className="text-xs">{t('Billing region', 'Region penagihan')}<select className={input} value={edit.payment_region || ''} onChange={(e) => setEdit({ ...edit, payment_region: e.target.value || null })}>
        <option value="international">international (Stripe, USD)</option><option value="indonesia">indonesia (Midtrans, IDR)</option><option value="">{t('not available', 'tidak tersedia')}</option></select></label>
      <label className="text-xs">{t('Default language', 'Bahasa default')}<select className={input} value={edit.default_locale} onChange={(e) => setEdit({ ...edit, default_locale: e.target.value })}>{locales.map((l) => <option key={l.code} value={l.code}>{l.code}</option>)}</select></label>
      <label className="text-xs">{t('Default timezone (IANA)', 'Zona waktu default (IANA)')}<input className={input} value={edit.default_timezone} onChange={(e) => setEdit({ ...edit, default_timezone: e.target.value.trim() })} /></label>
      <label className="text-xs">{t('Postal code pattern (regex, optional)', 'Pola kode pos (regex, opsional)')}<input className={input} value={edit.address_format.postal_code_pattern || ''} onChange={(e) => setEdit({ ...edit, address_format: { ...edit.address_format, postal_code_pattern: e.target.value } })} /></label>
      <label className="text-xs">{t('Registration label (English)', 'Label registrasi (Inggris)')}<input className={input} value={edit.registration_label_en} onChange={(e) => setEdit({ ...edit, registration_label_en: e.target.value })} /></label>
      <label className="text-xs">{t('Registration label (Indonesian)', 'Label registrasi (Indonesia)')}<input className={input} value={edit.registration_label_id} onChange={(e) => setEdit({ ...edit, registration_label_id: e.target.value })} /></label>
      <label className="text-xs sm:col-span-2">{t('Registration identifier pattern (regex, optional)', 'Pola nomor registrasi (regex, opsional)')}<input className={input} value={edit.registration_pattern || ''} onChange={(e) => setEdit({ ...edit, registration_pattern: e.target.value })} /></label>
      {hasCaptureAge && edit.country_code !== 'ZZ' ? <label className="text-xs sm:col-span-2">{t('Minimum age for Capture contributors', 'Usia minimum kontributor Capture')}
        <input type="number" inputMode="numeric" min={1} max={120} step={1} className={input} value={age ?? ''} onChange={(e) => setEdit({ ...edit, capture_minimum_age: e.target.value === '' ? null : Number(e.target.value) })} />
        <span className="mt-1 block text-[var(--egvox-text-muted)]">{t('Empty means not decided. Tasks for this country cannot be released.', 'Kosong berarti belum diputuskan. Task untuk negara ini tidak dapat dirilis.')}</span></label> : null}
      <div className="sm:col-span-2"><p className="text-xs font-semibold">{t('Address fields (used / required)', 'Kolom alamat (dipakai / wajib)')}</p>
        <div className="mt-1 grid gap-1 sm:grid-cols-2 lg:grid-cols-3">{FIELDS.map((f) => <div key={f} className="flex items-center gap-3 text-xs"><span className="w-24 font-mono">{f}</span>
          <label className="flex items-center gap-1"><input type="checkbox" checked={edit.address_format.fields.includes(f)} disabled={f === 'line1'} onChange={() => setEdit({ ...edit, address_format: { ...edit.address_format, fields: toggle(edit.address_format.fields, f) } })} />{t('used', 'dipakai')}</label>
          <label className="flex items-center gap-1"><input type="checkbox" checked={edit.address_format.required.includes(f)} onChange={() => setEdit({ ...edit, address_format: { ...edit.address_format, required: toggle(edit.address_format.required, f) } })} />{t('required', 'wajib')}</label></div>)}</div></div>
      <div className="flex gap-2 sm:col-span-2"><button className={primaryBtn} disabled={busy || !/^[A-Z]{2}$/.test(edit.country_code) || edit.name_en.length < 2 || edit.name_id.length < 2 || (age !== null && !(Number.isInteger(age) && age >= 1 && age <= 120))} onClick={() => save()}>{t('Save country', 'Simpan negara')}</button>
        <button className={secondaryBtn} onClick={() => setEdit(null)}>{t('Cancel', 'Batal')}</button></div></div> : null}
    <ConfirmDialog open={confirmClear} title={t('Clear the minimum age', 'Kosongkan usia minimum')} confirmLabel={t('Clear and save', 'Kosongkan dan simpan')} busy={busy} onClose={closeConfirm} onConfirm={() => save(true)}>
      <p>{edit ? t(`Clear the minimum age for ${edit.name_en}? New tasks for this country cannot be released.`, `Kosongkan usia minimum untuk ${edit.name_id}? Task baru untuk negara ini tidak dapat dirilis.`) : ''}</p></ConfirmDialog></section>;
};

const CapabilitiesSection: React.FC<{ items: Capability[]; busy: boolean; act: Act }> = ({ items, busy, act }) => {
  const { t } = useT();
  const [draft, setDraft] = useState({ provider: 'stripe', country_code: '', currency: 'USD', capability: 'collect', status: 'enabled', min_minor: '', max_minor: '', note: '' });
  const put = (body: Record<string, unknown>) => act(() => send('PUT', '/admin/global/provider-capabilities', body), t('Capability saved.', 'Kapabilitas disimpan.'));
  const num = (v: string) => (v.trim() ? Number(v) : null);
  return <section className={card}><h3 className="font-bold">{t('Payment provider country capabilities', 'Kapabilitas penyedia pembayaran per negara')}</h3>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t('Collection (top-ups) and payouts per provider, country and currency, in minor units. A country without its own row uses the ZZ row; no row means not offered.', 'Penagihan (top-up) dan pencairan per penyedia, negara, dan mata uang, dalam unit minor. Negara tanpa baris sendiri memakai baris ZZ; tanpa baris berarti tidak tersedia.')}</p>
    <div className="mt-2 overflow-x-auto"><table className="w-full text-sm"><thead><tr className="text-left text-xs text-[var(--egvox-text-muted)]"><th className="py-1">{t('Provider', 'Penyedia')}</th><th>{t('Country', 'Negara')}</th><th>{t('Currency', 'Mata uang')}</th><th>{t('Capability', 'Kapabilitas')}</th><th>Min</th><th>Max</th><th>{t('Status', 'Status')}</th></tr></thead>
      <tbody>{items.map((r) => <tr key={r.id} className="border-t"><td className="py-2">{r.provider}{r.provider_configured ? '' : <span className="ml-1 text-xs text-amber-700">({t('not configured', 'belum dikonfigurasi')})</span>}</td><td className="font-mono">{r.country_code}</td><td>{r.currency}</td><td>{r.capability}</td>
        <td className="font-mono text-xs">{r.min_minor ?? '—'}</td><td className="font-mono text-xs">{r.max_minor ?? '—'}</td>
        <td><button className={secondaryBtn} disabled={busy} onClick={() => void put({ provider: r.provider, country_code: r.country_code, currency: r.currency, capability: r.capability, status: r.status === 'enabled' ? 'disabled' : 'enabled', min_minor: r.min_minor, max_minor: r.max_minor, note: r.note })}><StatusPill value={r.status} /></button></td></tr>)}</tbody></table></div>
    <form className="mt-3 grid gap-2 sm:grid-cols-8" onSubmit={(e) => { e.preventDefault(); void put({ ...draft, country_code: draft.country_code.toUpperCase(), min_minor: num(draft.min_minor), max_minor: num(draft.max_minor), note: draft.note || null }); }}>
      <select className={input} value={draft.provider} onChange={(e) => setDraft({ ...draft, provider: e.target.value, currency: e.target.value === 'midtrans' ? 'IDR' : 'USD' })}><option value="stripe">stripe</option><option value="midtrans">midtrans</option></select>
      <input className={input} placeholder="ID / ZZ" value={draft.country_code} onChange={(e) => setDraft({ ...draft, country_code: e.target.value.replace(/[^a-zA-Z]/g, '').slice(0, 2) })} />
      <input className={input} value={draft.currency} disabled />
      <select className={input} value={draft.capability} onChange={(e) => setDraft({ ...draft, capability: e.target.value })}><option value="collect">collect</option><option value="payout">payout</option></select>
      <input className={input} inputMode="numeric" placeholder="min" value={draft.min_minor} onChange={(e) => setDraft({ ...draft, min_minor: e.target.value.replace(/\D/g, '') })} />
      <input className={input} inputMode="numeric" placeholder="max" value={draft.max_minor} onChange={(e) => setDraft({ ...draft, max_minor: e.target.value.replace(/\D/g, '') })} />
      <select className={input} value={draft.status} onChange={(e) => setDraft({ ...draft, status: e.target.value })}><option value="enabled">enabled</option><option value="disabled">disabled</option></select>
      <button type="submit" className={secondaryBtn} disabled={busy || draft.country_code.length !== 2}>{t('Save', 'Simpan')}</button></form></section>;
};

const DeliveryRulesSection: React.FC<{ items: Rule[]; busy: boolean; act: Act }> = ({ items, busy, act }) => {
  const { t, id } = useT();
  const [draft, setDraft] = useState({ country_code: '', status: 'basis_required', note: '' });
  const label: Record<string, [string, string]> = { allowed: ['allowed', 'diizinkan'], basis_required: ['transfer basis required', 'wajib dasar transfer'], blocked: ['blocked', 'diblokir'] };
  return <section className={card}><h3 className="font-bold">{t('International delivery rules', 'Aturan pengiriman internasional')}</h3>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t("Dataset download grants check the recipient's profile country and organization country. 'Transfer basis required' asks the grantor to record the cross-border basis (for example a signed transfer agreement).", "Pemberian akses unduh dataset memeriksa negara profil dan negara organisasi penerima. 'Wajib dasar transfer' meminta pemberi akses mencatat dasar transfer lintas negara (misalnya perjanjian transfer yang ditandatangani).")}</p>
    <ul className="mt-2 divide-y text-sm">{items.map((r) => <li key={r.country_code} className="flex flex-wrap items-center justify-between gap-2 py-2"><span><b className="font-mono">{r.country_code}</b>{r.note ? <span className="ml-2 text-xs text-[var(--egvox-text-muted)]">{r.note}</span> : null}</span>
      <span className="flex items-center gap-2"><StatusPill value={r.status} /><span className="text-xs">{(label[r.status] || [r.status, r.status])[id ? 1 : 0]}</span></span></li>)}</ul>
    <form className="mt-3 grid gap-2 sm:grid-cols-4" onSubmit={(e) => { e.preventDefault(); void act(() => send('PUT', `/admin/global/delivery-rules/${draft.country_code.toUpperCase()}`, { status: draft.status, note: draft.note || null }), t('Delivery rule saved.', 'Aturan pengiriman disimpan.')); }}>
      <input className={input} placeholder={t('Country (ISO) or ZZ', 'Negara (ISO) atau ZZ')} value={draft.country_code} onChange={(e) => setDraft({ ...draft, country_code: e.target.value.replace(/[^a-zA-Z]/g, '').slice(0, 2) })} />
      <select className={input} value={draft.status} onChange={(e) => setDraft({ ...draft, status: e.target.value })}>{Object.keys(label).map((s) => <option key={s} value={s}>{s}</option>)}</select>
      <input className={input} placeholder={t('Note (optional)', 'Catatan (opsional)')} value={draft.note} onChange={(e) => setDraft({ ...draft, note: e.target.value })} />
      <button type="submit" className={secondaryBtn} disabled={busy || draft.country_code.length !== 2}>{t('Save rule', 'Simpan aturan')}</button></form></section>;
};

const LegalSection: React.FC<{ items: Doc[]; locales: Locale[]; busy: boolean; act: Act }> = ({ items, locales, busy, act }) => {
  const { t, id } = useT();
  const [draft, setDraft] = useState({ document_kind: 'organization_terms', country_code: 'ZZ', locale: 'en', version: '', title: '', body: '' });
  const kinds: Record<string, [string, string]> = { organization_terms: ['Organization terms', 'Ketentuan organisasi'], freelancer_terms: ['Freelancer terms', 'Ketentuan freelancer'],
    recruiter_terms: ['Recruiter terms', 'Ketentuan perekrut'], privacy_notice: ['Privacy notice', 'Pemberitahuan privasi'], referral_terms: ['Referral program terms', 'Syarat program referral'],
    capture_consent: ['Capture consent', 'Persetujuan Capture'], capture_prohibited_scenes: ['Capture prohibited scenes', 'Adegan terlarang Capture'] };
  const k = (v: string) => (kinds[v] || [v, v])[id ? 1 : 0];
  return <section className={card}><h3 className="font-bold">{t('Legal documents', 'Dokumen legal')}</h3>
    <p className="text-xs text-[var(--egvox-text-muted)]">{t('Documents are written and approved by EgvoX legal. Publishing a version replaces the previous published version for the same country and language; published text cannot be edited. Once organization terms are published, new organizations must accept the published version.',
      'Dokumen ditulis dan disetujui oleh tim legal EgvoX. Menerbitkan versi menggantikan versi terbit sebelumnya untuk negara dan bahasa yang sama; teks yang sudah terbit tidak dapat diubah. Setelah ketentuan organisasi diterbitkan, organisasi baru wajib menyetujui versi tersebut.')}</p>
    {!items.length ? <p className="mt-3 text-sm text-[var(--egvox-text-muted)]">{t('No legal documents yet.', 'Belum ada dokumen legal.')}</p>
      : <ul className="mt-2 divide-y text-sm">{items.map((d) => <li key={d.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
        <span><b>{d.title}</b><span className="block text-xs text-[var(--egvox-text-muted)]">{k(d.document_kind)} · {d.country_code} · {d.locale} · v{d.version} · {d.body_length} {t('characters', 'karakter')}</span></span>
        <span className="flex items-center gap-2"><StatusPill value={d.status} />
          {d.status === 'draft' ? <button className={primaryBtn} disabled={busy} onClick={() => void act(() => send('POST', `/admin/global/legal-documents/${d.id}/publish`), t('Published.', 'Diterbitkan.'))}>{t('Publish', 'Terbitkan')}</button> : null}
          {d.status === 'published' ? <button className={secondaryBtn} disabled={busy} onClick={() => void act(() => send('POST', `/admin/global/legal-documents/${d.id}/retire`), t('Retired.', 'Dipensiunkan.'))}>{t('Retire', 'Pensiunkan')}</button> : null}</span></li>)}</ul>}
    <form className="mt-4 grid gap-2 sm:grid-cols-4" onSubmit={(e) => { e.preventDefault(); void act(() => send('POST', '/admin/global/legal-documents', { ...draft, country_code: draft.country_code.toUpperCase() }), t('Draft saved.', 'Draf disimpan.')).then(() => setDraft({ ...draft, version: '', title: '', body: '' })); }}>
      <select className={input} value={draft.document_kind} onChange={(e) => setDraft({ ...draft, document_kind: e.target.value })}>{Object.keys(kinds).map((x) => <option key={x} value={x}>{k(x)}</option>)}</select>
      <input className={input} placeholder="ZZ / ID" value={draft.country_code} onChange={(e) => setDraft({ ...draft, country_code: e.target.value.replace(/[^a-zA-Z]/g, '').slice(0, 2) })} />
      <select className={input} value={draft.locale} onChange={(e) => setDraft({ ...draft, locale: e.target.value })}>{locales.map((l) => <option key={l.code} value={l.code}>{l.code}</option>)}</select>
      <input className={input} placeholder={t('Version (YYYY-MM-DD)', 'Versi (YYYY-MM-DD)')} value={draft.version} onChange={(e) => setDraft({ ...draft, version: e.target.value.trim() })} />
      <input className={input + ' sm:col-span-4'} placeholder={t('Title', 'Judul')} value={draft.title} onChange={(e) => setDraft({ ...draft, title: e.target.value })} />
      <textarea className={input + ' sm:col-span-4'} rows={6} dir="auto" placeholder={t('Full text approved by legal (min. 50 characters)', 'Teks lengkap yang disetujui legal (min. 50 karakter)')} value={draft.body} onChange={(e) => setDraft({ ...draft, body: e.target.value })} />
      <button type="submit" className={secondaryBtn + ' sm:col-span-1'} disabled={busy || !/^[0-9]{4}-[0-9]{2}-[0-9]{2}(\.[0-9]{1,3})?$/.test(draft.version) || draft.title.trim().length < 3 || draft.body.trim().length < 50 || draft.country_code.length !== 2}>{t('Save draft', 'Simpan draf')}</button></form></section>;
};
