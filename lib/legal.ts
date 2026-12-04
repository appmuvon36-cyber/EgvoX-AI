// Public legal documents (GET /global/legal/{kind}). Text is supplied and published by the legal team in the
// Global operations console; nothing is generated here. Unpublished kinds render an honest "not yet published" state.
import { apiBaseUrl } from './server-env';

export const LEGAL_PAGES = {
  privacy: { kind: 'privacy_notice', en: 'Privacy Notice', id: 'Pemberitahuan Privasi' },
  'freelancer-terms': { kind: 'freelancer_terms', en: 'Freelancer Terms', id: 'Ketentuan Freelancer' },
  'recruiter-terms': { kind: 'recruiter_terms', en: 'Recruiter Terms', id: 'Ketentuan Recruiter' },
  'organization-terms': { kind: 'organization_terms', en: 'Organization Terms', id: 'Ketentuan Organisasi' },
  'referral-terms': { kind: 'referral_terms', en: 'Referral Program Terms', id: 'Syarat Program Referral' },
} as const;
export type LegalSlug = keyof typeof LEGAL_PAGES;

export interface LegalDocument { id: string; document_kind: string; country_code: string; locale: string; version: string; title: string; body: string; published_at: string }

export async function fetchLegal(slug: LegalSlug, locale: 'en' | 'id'): Promise<LegalDocument | null> {
  const base = apiBaseUrl();
  if (!base) return null;
  try {
    const r = await fetch(`${base}/api/v1/global/legal/${LEGAL_PAGES[slug].kind}?locale=${locale}`, { next: { revalidate: 300 } });
    return r.ok ? ((await r.json()) as LegalDocument) : null;
  } catch { return null; }
}
