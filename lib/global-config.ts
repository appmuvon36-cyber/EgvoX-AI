'use client';
// Phase 19 — country, locale and legal configuration from the FastAPI global operations API (no client-side country rules).
import { useEffect, useState } from 'react';
import { egvoxPublicApi } from '@/lib/egvox-api';

export type AddressField = 'line1' | 'line2' | 'district' | 'city' | 'region' | 'postal_code';
export interface CountryConfig {
  country_code: string; requested_country_code?: string; uses_default?: boolean;
  name_en: string; name_id: string; onboarding_status: 'open' | 'closed';
  payment_region: string | null; billing_available: boolean; default_locale: string; default_timezone: string;
  address_format: { fields: AddressField[]; required: AddressField[]; postal_code_pattern: string | null; labels: Record<string, Record<string, string>> };
  registration_label_en: string; registration_label_id: string; registration_pattern: string | null; config_version?: number;
}
export interface LegalDocument { id: string; document_kind: string; country_code: string; locale: string; version: string; title: string; body: string; published_at: string }
export interface LocaleOption { code: string; english_name: string; native_name: string; direction: 'ltr' | 'rtl' }

const DEFAULT_LABELS: Record<AddressField, { en: string; id: string }> = {
  line1: { en: 'Street address', id: 'Alamat jalan' },
  line2: { en: 'Address line 2 (optional)', id: 'Alamat baris 2 (opsional)' },
  district: { en: 'District', id: 'Kecamatan' },
  city: { en: 'City', id: 'Kota' },
  region: { en: 'State / Province', id: 'Provinsi / Negara bagian' },
  postal_code: { en: 'Postal code', id: 'Kode pos' },
};
export const addressLabel = (cfg: CountryConfig, field: AddressField, locale: string) =>
  cfg.address_format.labels?.[field]?.[locale] || DEFAULT_LABELS[field][locale === 'id' ? 'id' : 'en'];
export const countryName = (c: Pick<CountryConfig, 'name_en' | 'name_id'>, locale: string) => (locale === 'id' ? c.name_id : c.name_en);

/** Configured countries (without the 'ZZ' default row) for pickers. */
export function useConfiguredCountries() {
  const [items, setItems] = useState<CountryConfig[] | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    let live = true;
    egvoxPublicApi<{ items: CountryConfig[] }>('/global/countries')
      .then((r) => { if (live) setItems(r.items.filter((c) => c.country_code !== 'ZZ')); })
      .catch((e) => { if (live) setError(e instanceof Error ? e.message : 'Request failed'); });
    return () => { live = false; };
  }, []);
  return { items, error };
}

/** Effective configuration for one ISO country code (its own row or the default). Results are keyed by the request. */
export function useCountryConfig(countryCode: string) {
  const cc = countryCode.trim().toUpperCase();
  const valid = /^[A-Z]{2}$/.test(cc);
  const [state, setState] = useState<{ key: string; cfg: CountryConfig | null; error: string } | null>(null);
  useEffect(() => {
    if (!valid) return;
    let live = true;
    egvoxPublicApi<CountryConfig>('/global/countries/' + cc)
      .then((r) => { if (live) setState({ key: cc, cfg: r, error: '' }); })
      .catch((e) => { if (live) setState({ key: cc, cfg: null, error: e instanceof Error ? e.message : 'Request failed' }); });
    return () => { live = false; };
  }, [cc, valid]);
  const current = valid && state?.key === cc ? state : null;
  return { cfg: current?.cfg ?? null, error: current?.error ?? '' };
}

/** Published legal document for a country and locale: undefined while loading, null when none is published (honest empty state). */
export function useLegalDocument(kind: string, countryCode: string, locale: string) {
  const cc = countryCode.trim().toUpperCase();
  const lang = locale === 'id' ? 'id' : 'en';
  const key = `${kind}|${cc}|${lang}`;
  const valid = /^[A-Z]{2}$/.test(cc);
  const [state, setState] = useState<{ key: string; doc: LegalDocument | null } | null>(null);
  useEffect(() => {
    if (!valid) return;
    let live = true;
    egvoxPublicApi<LegalDocument>(`/global/legal/${kind}?country=${cc}&locale=${lang}`)
      .then((r) => { if (live) setState({ key, doc: r }); })
      .catch(() => { if (live) setState({ key, doc: null }); });
    return () => { live = false; };
  }, [kind, cc, lang, key, valid]);
  return valid && state?.key === key ? state.doc : undefined;
}

export function useLocales() {
  const [items, setItems] = useState<LocaleOption[] | null>(null);
  useEffect(() => {
    let live = true;
    egvoxPublicApi<{ items: LocaleOption[] }>('/global/locales').then((r) => { if (live) setItems(r.items); }).catch(() => { if (live) setItems([]); });
    return () => { live = false; };
  }, []);
  return items;
}

export interface ActivityDomain { slug: string; label_en: string; label_id: string; children: { slug: string; label_en: string; label_id: string }[] }
/** Active activity taxonomy (domains → sub-activities) from FastAPI; empty list on failure (honest empty state). */
export function useActivityTaxonomy() {
  const [items, setItems] = useState<ActivityDomain[] | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    let live = true;
    egvoxPublicApi<{ items: ActivityDomain[] }>('/global/activity-taxonomy')
      .then((r) => { if (live) setItems(r.items); })
      .catch((e) => { if (live) { setItems([]); setError(e instanceof Error ? e.message : 'Request failed'); } });
    return () => { live = false; };
  }, []);
  return { items, error };
}
