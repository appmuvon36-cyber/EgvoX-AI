'use client';
// Freelancer onboarding capability profile: editor for the freelancer's workspace and a read-only summary for moderators.
// Data: GET/PUT /api/v1/me/onboarding-profile (validated by FastAPI and the database guard).
import React, { useEffect, useState } from 'react';
import { egvoxApi } from '@/lib/egvox-api';
import { useActivityTaxonomy } from '@/lib/global-config';
import * as O from '@/lib/onboarding-options';
import { ActivityPicker, ChipGroup, SingleSelect } from '@/apps/web/shared/OnboardingFields';

export interface CapabilityProfile {
  activity_slugs: string[]; languages: string[]; weekly_hours: number | null;
  capture: { device_types?: string[]; device_models?: string[]; phone_platform?: string | null; mounts?: string[]; max_resolution?: string | null; max_frame_rate?: string | null; features?: string[]; environments?: string[] };
  annotation: { annotation_types?: string[]; tools?: string[]; experience_years?: number | null };
  qa: { review_types?: string[]; experience_years?: number | null };
  updated_at?: string | null;
}
const empty = (): CapabilityProfile => ({ activity_slugs: [], languages: [], weekly_hours: null, capture: {}, annotation: {}, qa: {} });
const labels = (opts: readonly O.Opt[], values: string[] | undefined, locale: string) => (values || []).map((v) => { const o = opts.find((x) => x[0] === v); return o ? O.label(o, locale) : v; });
const intOrNull = (v: string) => { const n = parseInt(v, 10); return Number.isFinite(n) ? n : null; };
const inputCls = 'mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5 text-sm';

/** Read-only, labelled summary (moderator queue and freelancer view). */
export function CapabilitySummary({ value, locale }: { value: Partial<CapabilityProfile> | null | undefined; locale: string }) {
  const isId = locale === 'id';
  const { items } = useActivityTaxonomy();
  if (!value) return <p className="text-xs text-[var(--egvox-text-muted)]">{isId ? 'Profil kapabilitas belum diisi.' : 'No capability profile yet.'}</p>;
  const names = new Map<string, string>();
  for (const d of items || []) { names.set(d.slug, isId ? d.label_id : d.label_en); for (const c of d.children) names.set(c.slug, isId ? c.label_id : c.label_en); }
  const rows: [string, string[]][] = [
    [isId ? 'Aktivitas' : 'Activities', (value.activity_slugs || []).map((s) => names.get(s) || s)],
    [isId ? 'Bahasa' : 'Languages', labels(O.LANGUAGES, value.languages, locale)],
    [isId ? 'Perangkat' : 'Devices', labels(O.DEVICE_TYPES, value.capture?.device_types, locale)],
    [isId ? 'Model perangkat' : 'Device models', value.capture?.device_models || []],
    [isId ? 'Platform smartphone' : 'Smartphone platform', labels(O.PHONE_PLATFORMS, value.capture?.phone_platform ? [value.capture.phone_platform] : [], locale)],
    [isId ? 'Dudukan' : 'Mounts', labels(O.MOUNTS, value.capture?.mounts, locale)],
    [isId ? 'Resolusi / FPS maks.' : 'Max resolution / FPS', [value.capture?.max_resolution, value.capture?.max_frame_rate ? value.capture.max_frame_rate + ' fps' : null].filter(Boolean) as string[]],
    [isId ? 'Fitur perekaman' : 'Capture features', labels(O.CAPTURE_FEATURES, value.capture?.features, locale)],
    [isId ? 'Lingkungan' : 'Environments', labels(O.ENVIRONMENTS, value.capture?.environments, locale)],
    [isId ? 'Jenis anotasi' : 'Annotation types', labels(O.ANNOTATION_TYPES, value.annotation?.annotation_types, locale)],
    [isId ? 'Tools anotasi' : 'Annotation tools', labels(O.ANNOTATION_TOOLS, value.annotation?.tools, locale)],
    [isId ? 'Jenis review QA' : 'QA review types', labels(O.QA_TYPES, value.qa?.review_types, locale)],
  ];
  const extra: string[] = [];
  if (value.weekly_hours) extra.push(isId ? `${value.weekly_hours} jam/minggu` : `${value.weekly_hours} h/week`);
  if (value.annotation?.experience_years != null) extra.push(isId ? `Anotasi ${value.annotation.experience_years} th` : `Annotation ${value.annotation.experience_years} yrs`);
  if (value.qa?.experience_years != null) extra.push(isId ? `QA ${value.qa.experience_years} th` : `QA ${value.qa.experience_years} yrs`);
  return <dl className="grid gap-2 text-xs sm:grid-cols-2">
    {rows.filter(([, v]) => v.length).map(([k, v]) => <div key={k}><dt className="font-semibold">{k}</dt><dd className="text-[var(--egvox-text-secondary)]">{v.join(' · ')}</dd></div>)}
    {extra.length ? <div><dt className="font-semibold">{isId ? 'Ketersediaan & pengalaman' : 'Availability & experience'}</dt><dd className="text-[var(--egvox-text-secondary)]">{extra.join(' · ')}</dd></div> : null}
  </dl>;
}

/** Editor in the freelancer workspace. */
export function CapabilityProfileEditor({ locale }: { locale: string }) {
  const isId = locale === 'id';
  const [v, setV] = useState<CapabilityProfile | null>(null);
  const [models, setModels] = useState('');
  const [state, setState] = useState<{ busy: boolean; error: string; notice: string; editing: boolean }>({ busy: false, error: '', notice: '', editing: false });
  useEffect(() => {
    let live = true;
    egvoxApi<{ profile: Partial<CapabilityProfile> | null }>('/me/onboarding-profile')
      .then((r) => { if (!live) return; const p = { ...empty(), ...(r.profile || {}) }; setV(p); setModels((p.capture.device_models || []).join(', ')); })
      .catch((e) => { if (live) { setV(empty()); setState((s) => ({ ...s, error: e instanceof Error ? e.message : 'Request failed' })); } });
    return () => { live = false; };
  }, []);
  if (!v) return <p className="text-xs text-[var(--egvox-text-muted)]">{isId ? 'Memuat profil kapabilitas…' : 'Loading capability profile…'}</p>;
  const setC = (k: keyof CapabilityProfile['capture']) => (x: unknown) => setV({ ...v, capture: { ...v.capture, [k]: x } });
  const save = async () => {
    setState((s) => ({ ...s, busy: true, error: '', notice: '' }));
    try {
      const body = { activity_slugs: v.activity_slugs, languages: v.languages, weekly_hours: v.weekly_hours,
        capture: { device_types: v.capture.device_types || [], device_models: models.split(',').map((m) => m.trim()).filter(Boolean).slice(0, 6), phone_platform: (v.capture.device_types || []).includes('smartphone') ? v.capture.phone_platform || null : null,
          mounts: v.capture.mounts || [], max_resolution: v.capture.max_resolution || null, max_frame_rate: v.capture.max_frame_rate || null, features: v.capture.features || [], environments: v.capture.environments || [] },
        annotation: { annotation_types: v.annotation.annotation_types || [], tools: v.annotation.tools || [], experience_years: v.annotation.experience_years ?? null },
        qa: { review_types: v.qa.review_types || [], experience_years: v.qa.experience_years ?? null } };
      await egvoxApi('/me/onboarding-profile', { method: 'PUT', body: JSON.stringify(body) });
      setState({ busy: false, error: '', notice: isId ? 'Profil kapabilitas tersimpan.' : 'Capability profile saved.', editing: false });
    } catch (e) { setState((s) => ({ ...s, busy: false, error: e instanceof Error ? e.message : 'Save failed' })); }
  };
  return <section className="space-y-4 rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5">
    <div className="flex flex-wrap items-center justify-between gap-2"><div><h2 className="font-bold">{isId ? 'Profil Kapabilitas' : 'Capability Profile'}</h2>
      <p className="text-xs text-[var(--egvox-text-muted)]">{isId ? 'Aktivitas, perangkat, keahlian anotasi dan QA yang ditinjau moderator.' : 'Activities, devices, annotation and QA skills reviewed by moderators.'}</p></div>
      <button type="button" onClick={() => setState((s) => ({ ...s, editing: !s.editing, notice: '' }))} className="rounded-lg border border-[var(--egvox-border-default)] px-3 py-2 text-xs font-semibold">{state.editing ? (isId ? 'Batal' : 'Cancel') : (isId ? 'Ubah' : 'Edit')}</button></div>
    {state.notice ? <p role="status" className="text-xs text-[#16835D]">{state.notice}</p> : null}
    {state.error ? <p role="alert" className="text-xs text-red-600">{state.error}</p> : null}
    {!state.editing ? <CapabilitySummary value={v} locale={locale} /> : <div className="space-y-4">
      <ActivityPicker locale={locale} title={isId ? 'Kategori aktivitas' : 'Activity categories'} value={v.activity_slugs} onChange={(x) => setV({ ...v, activity_slugs: x })} />
      <ChipGroup locale={locale} title={isId ? 'Bahasa' : 'Languages'} options={O.LANGUAGES} value={v.languages} onChange={(x) => setV({ ...v, languages: x })} />
      <label className="block text-xs font-semibold">{isId ? 'Ketersediaan per minggu (jam)' : 'Weekly availability (hours)'}<input type="number" min={1} max={80} value={v.weekly_hours ?? ''} onChange={(e) => setV({ ...v, weekly_hours: intOrNull(e.target.value) })} className={inputCls} /></label>
      <ChipGroup locale={locale} title={isId ? 'Jenis perangkat' : 'Device types'} options={O.DEVICE_TYPES} value={v.capture.device_types || []} onChange={setC('device_types')} />
      {(v.capture.device_types || []).includes('smartphone') ? <SingleSelect locale={locale} title={isId ? 'Platform smartphone' : 'Smartphone platform'} options={O.PHONE_PLATFORMS} value={v.capture.phone_platform || ''} onChange={setC('phone_platform')} placeholder={isId ? 'Pilih' : 'Select'} /> : null}
      <label className="block text-xs font-semibold">{isId ? 'Model perangkat (koma, maks. 6)' : 'Device models (comma-separated, max 6)'}<input value={models} maxLength={500} onChange={(e) => setModels(e.target.value)} className={inputCls} /></label>
      <ChipGroup locale={locale} title={isId ? 'Dudukan kamera' : 'Mounts'} options={O.MOUNTS} value={v.capture.mounts || []} onChange={setC('mounts')} />
      <div className="grid gap-3 sm:grid-cols-2"><SingleSelect locale={locale} title={isId ? 'Resolusi maksimum' : 'Maximum resolution'} options={O.RESOLUTIONS} value={v.capture.max_resolution || ''} onChange={setC('max_resolution')} placeholder={isId ? 'Pilih' : 'Select'} />
        <SingleSelect locale={locale} title={isId ? 'Frame rate maksimum' : 'Maximum frame rate'} options={O.FRAME_RATES} value={v.capture.max_frame_rate || ''} onChange={setC('max_frame_rate')} placeholder={isId ? 'Pilih' : 'Select'} /></div>
      <ChipGroup locale={locale} title={isId ? 'Fitur perekaman' : 'Capture features'} options={O.CAPTURE_FEATURES} value={v.capture.features || []} onChange={setC('features')} />
      <ChipGroup locale={locale} title={isId ? 'Lingkungan' : 'Environments'} options={O.ENVIRONMENTS} value={v.capture.environments || []} onChange={setC('environments')} />
      <ChipGroup locale={locale} title={isId ? 'Jenis anotasi' : 'Annotation types'} options={O.ANNOTATION_TYPES} value={v.annotation.annotation_types || []} onChange={(x) => setV({ ...v, annotation: { ...v.annotation, annotation_types: x } })} />
      <ChipGroup locale={locale} title={isId ? 'Tools anotasi' : 'Annotation tools'} options={O.ANNOTATION_TOOLS} value={v.annotation.tools || []} onChange={(x) => setV({ ...v, annotation: { ...v.annotation, tools: x } })} />
      <label className="block text-xs font-semibold">{isId ? 'Pengalaman anotasi (tahun)' : 'Annotation experience (years)'}<input type="number" min={0} max={40} value={v.annotation.experience_years ?? ''} onChange={(e) => setV({ ...v, annotation: { ...v.annotation, experience_years: intOrNull(e.target.value) } })} className={inputCls} /></label>
      <ChipGroup locale={locale} title={isId ? 'Jenis review QA' : 'QA review types'} options={O.QA_TYPES} value={v.qa.review_types || []} onChange={(x) => setV({ ...v, qa: { ...v.qa, review_types: x } })} />
      <label className="block text-xs font-semibold">{isId ? 'Pengalaman QA (tahun)' : 'QA experience (years)'}<input type="number" min={0} max={40} value={v.qa.experience_years ?? ''} onChange={(e) => setV({ ...v, qa: { ...v.qa, experience_years: intOrNull(e.target.value) } })} className={inputCls} /></label>
      <button type="button" disabled={state.busy} onClick={save} className="h-10 rounded-xl bg-[#027F86] px-5 text-sm font-semibold text-white disabled:opacity-50">{state.busy ? '…' : (isId ? 'Simpan profil kapabilitas' : 'Save capability profile')}</button>
    </div>}
  </section>;
}
