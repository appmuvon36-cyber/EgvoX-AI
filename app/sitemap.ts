import type { MetadataRoute } from 'next';
import { localePath } from '@/lib/locale-path';
import { SITE_URL } from '@/lib/seo';
import { fetchPublishedContentList } from '@/lib/server-public-content';
import { LEGAL_PAGES, fetchLegal, type LegalSlug } from '@/lib/legal';
import { fetchAllPublic, fetchTaxonomy, type PublicProjectSummary, type PublicServiceSummary } from '@/lib/server-public-api';

export const dynamic = 'force-dynamic';

// Only indexable public pages backed by published records. Each URL is listed for EN (root) and ID (/id) with
// reciprocal hreflang alternates plus x-default.
export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const entries: MetadataRoute.Sitemap = [];
  const add = (path: string, o: { priority: number; changeFrequency: 'daily' | 'weekly' | 'monthly'; lastModified?: string }) => {
    const languages = { en: SITE_URL + localePath(path, 'en'), id: SITE_URL + localePath(path, 'id'), 'x-default': SITE_URL + localePath(path, 'en') };
    for (const locale of ['en', 'id'] as const) {
      entries.push({ url: SITE_URL + localePath(path, locale), alternates: { languages }, ...o, lastModified: o.lastModified || undefined });
    }
  };

  add('/', { priority: 1, changeFrequency: 'weekly' });
  for (const p of ['/marketplace', '/marketplace/services', '/marketplace/projects']) add(p, { priority: 0.9, changeFrequency: 'daily' });
  add('/enterprise/partnership', { priority: 0.8, changeFrequency: 'monthly' });
  add('/resources', { priority: 0.6, changeFrequency: 'weekly' });
  add('/status', { priority: 0.3, changeFrequency: 'monthly' });
  add('/legal', { priority: 0.3, changeFrequency: 'monthly' });

  const [taxonomy, services, projects, idResources, enResources] = await Promise.all([
    fetchTaxonomy(),
    fetchAllPublic<PublicServiceSummary>('public/services'),
    fetchAllPublic<PublicProjectSummary>('public/projects'),
    fetchPublishedContentList('resource', 'id'),
    fetchPublishedContentList('resource', 'en'),
  ]);
  for (const d of taxonomy) add('/categories/' + d.slug, { priority: 0.7, changeFrequency: 'weekly' });
  const handles = new Set<string>();
  for (const s of services) {
    add('/services/' + encodeURIComponent(s.slug), { priority: 0.7, changeFrequency: 'weekly', lastModified: s.published_at });
    if (s.public_handle) handles.add(s.public_handle);
  }
  for (const h of handles) add('/freelancers/' + encodeURIComponent(h), { priority: 0.6, changeFrequency: 'weekly' });
  for (const p of projects) add('/marketplace/projects/' + encodeURIComponent(p.slug), { priority: 0.7, changeFrequency: 'daily', lastModified: p.published_at });

  const resources = new Map<string, string>();
  for (const item of [...idResources, ...enResources]) {
    const previous = resources.get(item.slug);
    if (!previous || Date.parse(item.updated_at) > Date.parse(previous)) resources.set(item.slug, item.updated_at);
  }
  for (const [slug, updatedAt] of resources) add('/resources/' + encodeURIComponent(slug), { priority: 0.5, changeFrequency: 'monthly', lastModified: updatedAt });
  for (const slug of Object.keys(LEGAL_PAGES) as LegalSlug[]) {
    const doc = await fetchLegal(slug, 'en');
    if (doc) add('/legal/' + slug, { priority: 0.3, changeFrequency: 'monthly', lastModified: doc.published_at });
  }
  return entries;
}
