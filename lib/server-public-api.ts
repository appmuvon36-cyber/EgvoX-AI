// Server-side reads of public FastAPI resources for metadata, JSON-LD and the sitemap (cached; null on any failure).
import { apiBaseUrl } from './server-env';

async function get<T>(path: string, revalidate = 300): Promise<T | null> {
  const base = apiBaseUrl();
  if (!base) return null;
  try {
    const r = await fetch(base + '/api/v1/' + path, { next: { revalidate } });
    return r.ok ? ((await r.json()) as T) : null;
  } catch { return null; }
}

export interface TaxonomyDomain { slug: string; label_en: string; label_id: string; children: { slug: string; label_en: string; label_id: string }[] }
export interface PublicServiceSummary { slug: string; title: string; summary: string; role_id: string; country_code: string; city: string; public_handle: string; capability_tags?: string[]; published_at?: string; qualification_status?: string }
export interface PublicProjectSummary { slug: string; title: string; summary: string; activity_category: string; vendor_name: string; vendor_country: string; published_at?: string; deadline?: string | null; application_closes_at?: string | null; applications_open?: boolean }
export interface PublicFreelancerSummary { profile: { public_handle: string; headline: string; biography: string; country_code: string; city: string; experience_years: number }; services: { slug: string; title: string; role_id: string }[] }

export const fetchTaxonomy = async () => (await get<{ items: TaxonomyDomain[] }>('global/activity-taxonomy', 3600))?.items || [];
export const fetchPublicService = (slug: string) => get<PublicServiceSummary>('public/services/' + encodeURIComponent(slug));
export const fetchPublicProject = (slug: string) => get<PublicProjectSummary>('public/projects/' + encodeURIComponent(slug));
export const fetchPublicFreelancer = (handle: string) => get<PublicFreelancerSummary>('public/freelancers/' + encodeURIComponent(handle));

export async function fetchAllPublic<T>(path: 'public/services' | 'public/projects', max = 1000): Promise<T[]> {
  const out: T[] = [];
  for (let offset = 0; offset < max; offset += 100) {
    const page = await get<{ items: T[] }>(`${path}?limit=100&offset=${offset}`, 900);
    if (!page) break;
    out.push(...page.items);
    if (page.items.length < 100) break;
  }
  return out;
}
