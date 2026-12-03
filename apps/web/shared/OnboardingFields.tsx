'use client';
// Shared onboarding / intake fields in the existing Web PWA visual language: searchable country select (all ISO 3166-1
// countries, localized names), hierarchical activity picker (FastAPI taxonomy) and multi-select chip groups.
import React, { useId, useMemo, useState, useSyncExternalStore } from 'react';

// Country names come from the browser's Intl data, which can differ from the server's ICU build; render them only on
// the client so hydration never mismatches.
const noop = () => () => {};
const useMounted = () => useSyncExternalStore(noop, () => true, () => false);
import { countryOptions } from '@/lib/countries';
import { useActivityTaxonomy } from '@/lib/global-config';
import { ANNOTATION_TYPES, DELIVERY_FORMATS, DEVICE_TYPES, MODALITIES, USE_CASES, label, type Opt } from '@/lib/onboarding-options';

const inputCls = 'mt-1 w-full rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] px-3 py-2.5 text-sm';

export function CountrySelect({ value, onChange, locale, label: text, required = true, id }: { value: string; onChange: (code: string) => void; locale: string; label: string; required?: boolean; id?: string }) {
  const isId = locale === 'id';
  const [q, setQ] = useState('');
  const mounted = useMounted();
  const all = useMemo(() => (mounted ? countryOptions(locale) : []), [locale, mounted]);
  const list = useMemo(() => { const n = q.trim().toLowerCase(); return n ? all.filter((c) => c.name.toLowerCase().includes(n) || c.code.toLowerCase() === n) : all; }, [all, q]);
  const selected = all.find((c) => c.code === value);
  const autoId = useId();
  const selectId = id || autoId;
  return <div className="block text-xs font-semibold">
    <label htmlFor={selectId}>{text}</label>
    <input aria-label={isId ? 'Cari negara' : 'Search country'} value={q} onChange={(e) => setQ(e.target.value)} placeholder={isId ? 'Cari negara…' : 'Search countries…'} className={inputCls} />
    <select id={selectId} required={required} value={value} onChange={(e) => { onChange(e.target.value); setQ(''); }} size={q ? Math.min(6, Math.max(2, list.length)) : 1} className={inputCls}>
      {!value ? <option value="">{isId ? 'Pilih negara' : 'Select a country'}</option> : null}
      {selected && !list.some((c) => c.code === value) ? <option value={selected.code}>{selected.name}</option> : null}
      {list.map((c) => <option key={c.code} value={c.code}>{c.name}</option>)}
    </select>
  </div>;
}

export function ChipGroup({ title, options, value, onChange, locale, max, hint }: { title: string; options: readonly Opt[]; value: string[]; onChange: (v: string[]) => void; locale: string; max?: number; hint?: string }) {
  const toggle = (v: string) => onChange(value.includes(v) ? value.filter((x) => x !== v) : (max && value.length >= max ? value : [...value, v]));
  return <fieldset className="space-y-1.5"><legend className="text-xs font-semibold">{title}</legend>
    {hint ? <p className="text-[11px] text-[var(--egvox-text-muted)]">{hint}</p> : null}
    <div className="flex flex-wrap gap-1.5">{options.map((o) => { const on = value.includes(o[0]); return <button type="button" key={o[0]} aria-pressed={on} onClick={() => toggle(o[0])}
      className={`rounded-full border px-3 py-1.5 text-xs transition-colors ${on ? 'border-[#027F86] bg-[#027F86] text-white' : 'border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] text-[var(--egvox-text-secondary)] hover:border-[#027F86]'}`}>{label(o, locale)}</button>; })}</div>
  </fieldset>;
}

export function SingleSelect({ title, options, value, onChange, locale, placeholder }: { title: string; options: readonly Opt[]; value: string; onChange: (v: string) => void; locale: string; placeholder: string }) {
  return <label className="block text-xs font-semibold">{title}<select value={value} onChange={(e) => onChange(e.target.value)} className={inputCls}>
    <option value="">{placeholder}</option>{options.map((o) => <option key={o[0]} value={o[0]}>{label(o, locale)}</option>)}</select></label>;
}

/** Activity domains with expandable sub-activities; selecting a domain selects the whole domain. */
export function ActivityPicker({ value, onChange, locale, title, max = 40 }: { value: string[]; onChange: (v: string[]) => void; locale: string; title: string; max?: number }) {
  const isId = locale === 'id';
  const { items, error } = useActivityTaxonomy();
  const [open, setOpen] = useState<string>('');
  const name = (x: { label_en: string; label_id: string }) => (isId ? x.label_id : x.label_en);
  const toggle = (slug: string) => onChange(value.includes(slug) ? value.filter((s) => s !== slug) : (value.length >= max ? value : [...value, slug]));
  if (items === null) return <p className="text-xs text-[var(--egvox-text-muted)]">{isId ? 'Memuat kategori aktivitas…' : 'Loading activity categories…'}</p>;
  if (!items.length) return <p role="alert" className="text-xs text-red-600">{isId ? 'Kategori aktivitas tidak dapat dimuat.' : 'Activity categories could not be loaded.'}{error ? ` ${error}` : ''}</p>;
  return <fieldset className="space-y-2"><legend className="text-xs font-semibold">{title}</legend>
    <p className="text-[11px] text-[var(--egvox-text-muted)]">{isId ? `Pilih domain dan/atau aktivitas spesifik (maks. ${max}). Terpilih: ${value.length}.` : `Choose domains and/or specific activities (max ${max}). Selected: ${value.length}.`}</p>
    <div className="divide-y rounded-xl border border-[var(--egvox-border-default)]">{items.map((d) => { const picked = d.children.filter((c) => value.includes(c.slug)).length;
      return <div key={d.slug} className="p-2">
        <div className="flex items-center justify-between gap-2">
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={value.includes(d.slug)} onChange={() => toggle(d.slug)} />{name(d)}</label>
          {d.children.length ? <button type="button" onClick={() => setOpen(open === d.slug ? '' : d.slug)} className="text-[11px] font-semibold text-[#027F86]">
            {open === d.slug ? (isId ? 'Tutup' : 'Hide') : (isId ? `Aktivitas (${d.children.length})` : `Activities (${d.children.length})`)}{picked ? ` · ${picked}` : ''}</button> : null}
        </div>
        {open === d.slug ? <div className="mt-2 flex flex-wrap gap-1.5 pl-6">{d.children.map((c) => { const on = value.includes(c.slug); return <button type="button" key={c.slug} aria-pressed={on} onClick={() => toggle(c.slug)}
          className={`rounded-full border px-2.5 py-1 text-[11px] ${on ? 'border-[#027F86] bg-[#027F86] text-white' : 'border-[var(--egvox-border-default)] text-[var(--egvox-text-secondary)]'}`}>{name(c)}</button>; })}</div> : null}
      </div>; })}</div>
  </fieldset>;
}

/** Data domain select for enterprise intake: active taxonomy domains (value = English label, as stored on the inquiry). */
export function DomainCategorySelect({ value, onChange, locale, label: text }: { value: string; onChange: (v: string) => void; locale: string; label: string }) {
  const isId = locale === 'id';
  const { items, error } = useActivityTaxonomy();
  return <label className="block text-xs font-semibold">{text}
    <select required value={value} onChange={(e) => onChange(e.target.value)} className={inputCls} disabled={items === null}>
      <option value="">{items === null ? (isId ? 'Memuat…' : 'Loading…') : (isId ? 'Pilih domain data' : 'Select a data domain')}</option>
      {(items || []).map((d) => <option key={d.slug} value={d.label_en}>{isId ? d.label_id : d.label_en}</option>)}
    </select>
    {items !== null && !items.length ? <span role="alert" className="mt-1 block text-[11px] font-normal text-red-600">{isId ? 'Domain data tidak dapat dimuat.' : 'Data domains could not be loaded.'}{error ? ` ${error}` : ''}</span> : null}
  </label>;
}

/** Multi-country selector (ISO codes) built on the searchable country list. */
export function CountryMultiSelect({ value, onChange, locale, label: text, max = 30 }: { value: string[]; onChange: (v: string[]) => void; locale: string; label: string; max?: number }) {
  const isId = locale === 'id';
  const mounted = useMounted();
  const names = useMemo(() => new Map(mounted ? countryOptions(locale).map((c) => [c.code, c.name]) : []), [locale, mounted]);
  return <div className="space-y-2">
    <CountrySelect required={false} locale={locale} label={text} value="" onChange={(c) => { if (c && !value.includes(c) && value.length < max) onChange([...value, c]); }} />
    {value.length ? <div className="flex flex-wrap gap-1.5">{value.map((c) => <button type="button" key={c} onClick={() => onChange(value.filter((x) => x !== c))} aria-label={(isId ? 'Hapus ' : 'Remove ') + (names.get(c) || c)}
      className="rounded-full border border-[#027F86] bg-[#027F86]/10 px-2.5 py-1 text-[11px] text-[#027F86]">{names.get(c) || c} ×</button>)}</div> : null}
  </div>;
}

export interface InquirySpec { activity_slugs: string[]; use_cases: string[]; modalities: string[]; annotation_types: string[]; device_types: string[]; delivery_formats: string[]; target_countries: string[] }
export const emptyInquirySpec = (): InquirySpec => ({ activity_slugs: [], use_cases: [], modalities: [], annotation_types: [], device_types: [], delivery_formats: [], target_countries: [] });

/** Technical specification block shared by the enterprise partnership and corporate inquiry forms. */
export function InquirySpecificationFields({ value, onChange, locale }: { value: InquirySpec; onChange: (v: InquirySpec) => void; locale: string }) {
  const isId = locale === 'id';
  const set = <K extends keyof InquirySpec>(k: K) => (v: InquirySpec[K]) => onChange({ ...value, [k]: v });
  return <details className="rounded-xl border border-[var(--egvox-border-default)] p-4" open>
    <summary className="cursor-pointer text-sm font-bold">{isId ? 'Spesifikasi teknis dataset (opsional)' : 'Dataset technical specification (optional)'}</summary>
    <div className="mt-4 space-y-4">
      <ChipGroup locale={locale} title={isId ? 'Use case AI / Robotika' : 'AI / Robotics use cases'} options={USE_CASES} value={value.use_cases} onChange={set('use_cases')} />
      <ActivityPicker locale={locale} title={isId ? 'Aktivitas yang dibutuhkan' : 'Required activities'} value={value.activity_slugs} onChange={set('activity_slugs')} />
      <ChipGroup locale={locale} title={isId ? 'Modalitas data' : 'Data modalities'} options={MODALITIES} value={value.modalities} onChange={set('modalities')} />
      <ChipGroup locale={locale} title={isId ? 'Perangkat perekaman' : 'Capture devices'} options={DEVICE_TYPES} value={value.device_types} onChange={set('device_types')} />
      <ChipGroup locale={locale} title={isId ? 'Jenis anotasi' : 'Annotation types'} options={ANNOTATION_TYPES} value={value.annotation_types} onChange={set('annotation_types')} />
      <ChipGroup locale={locale} title={isId ? 'Format delivery' : 'Delivery formats'} options={DELIVERY_FORMATS} value={value.delivery_formats} onChange={set('delivery_formats')} />
      <CountryMultiSelect locale={locale} label={isId ? 'Negara target pengambilan data' : 'Target capture countries'} value={value.target_countries} onChange={set('target_countries')} />
    </div>
  </details>;
}

const filterCls = 'mt-1 w-full rounded-lg border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] p-2 text-xs';

/** Catalog filter: every ISO country (localized, client-rendered names) with an "all countries" option. */
export function CountryFilter({ value, onChange, locale }: { value: string; onChange: (v: string) => void; locale: string }) {
  const isId = locale === 'id';
  const mounted = useMounted();
  const list = useMemo(() => (mounted ? countryOptions(locale) : []), [locale, mounted]);
  return <label className="text-[11px] font-semibold">{isId ? 'Negara' : 'Country'}
    <select value={value} onChange={(e) => onChange(e.target.value)} className={filterCls}>
      <option value="">{isId ? 'Semua negara' : 'All countries'}</option>
      {value && !list.some((c) => c.code === value) ? <option value={value}>{value}</option> : null}
      {list.map((c) => <option key={c.code} value={c.code}>{c.name}</option>)}
    </select></label>;
}

/** Catalog filter: activity domains with their sub-activities (taxonomy). `valueKind` picks slug or English label values. */
export function ActivityFilter({ value, onChange, locale, valueKind = 'slug', label: text }: { value: string; onChange: (v: string) => void; locale: string; valueKind?: 'slug' | 'label_en'; label?: string }) {
  const isId = locale === 'id';
  const { items } = useActivityTaxonomy();
  const name = (x: { label_en: string; label_id: string }) => (isId ? x.label_id : x.label_en);
  return <label className="text-[11px] font-semibold">{text || (isId ? 'Kategori aktivitas' : 'Activity category')}
    <select value={value} onChange={(e) => onChange(e.target.value)} className={filterCls} disabled={items === null}>
      <option value="">{items === null ? (isId ? 'Memuat…' : 'Loading…') : (isId ? 'Semua aktivitas' : 'All activities')}</option>
      {(items || []).map((d) => valueKind === 'slug'
        ? <optgroup key={d.slug} label={name(d)}><option value={d.slug}>{name(d)} — {isId ? 'semua' : 'all'}</option>{d.children.map((c) => <option key={c.slug} value={c.slug}>{name(c)}</option>)}</optgroup>
        : <option key={d.slug} value={d.label_en}>{name(d)}</option>)}
    </select></label>;
}

/** Simple option-set filter for catalogs. */
export function OptionFilter({ title, options, value, onChange, locale }: { title: string; options: readonly Opt[]; value: string; onChange: (v: string) => void; locale: string }) {
  return <label className="text-[11px] font-semibold">{title}<select value={value} onChange={(e) => onChange(e.target.value)} className={filterCls}>
    <option value="">{locale === 'id' ? 'Semua' : 'Any'}</option>{options.map((o) => <option key={o[0]} value={o[0]}>{label(o, locale)}</option>)}</select></label>;
}
