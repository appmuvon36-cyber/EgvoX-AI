import type { MetadataRoute } from 'next';
import { localePath } from '@/lib/locale-path';
import { fetchPublishedContentList } from '@/lib/server-public-content';

export const dynamic = 'force-dynamic';

export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const base = (process.env.NEXT_PUBLIC_SITE_URL || 'https://egvox.com').replace(/\/$/, '');
  const staticRoutes = [
    '/', '/marketplace', '/marketplace/projects', '/marketplace/services',
    '/enterprise/partnership', '/resources', '/status',
  ];
  const entries: MetadataRoute.Sitemap = [];
  for (const path of staticRoutes) {
    const languages = {
      'id-ID': base + localePath(path, 'id'),
      'en-US': base + path,
    };
    for (const locale of ['en', 'id'] as const) {
      entries.push({
        url: base + localePath(path, locale),
        alternates: { languages },
        changeFrequency: path === '/' ? 'weekly' : 'monthly',
        priority: path === '/' ? 1 : 0.6,
      });
    }
  }

  const [idResources, enResources] = await Promise.all([
    fetchPublishedContentList('resource', 'id'),
    fetchPublishedContentList('resource', 'en'),
  ]);
  const resources = new Map<string, string>();
  for (const item of [...idResources, ...enResources]) {
    const previous = resources.get(item.slug);
    if (!previous || Date.parse(item.updated_at) > Date.parse(previous)) {
      resources.set(item.slug, item.updated_at);
    }
  }
  for (const [slug, updatedAt] of resources) {
    const resourcePath = '/resources/' + encodeURIComponent(slug);
    const languages = {
      'id-ID': base + localePath(resourcePath, 'id'),
      'en-US': base + resourcePath,
    };
    for (const locale of ['en', 'id'] as const) {
      entries.push({
        url: base + localePath(resourcePath, locale),
        lastModified: updatedAt,
        alternates: { languages },
        changeFrequency: 'monthly',
        priority: 0.5,
      });
    }
  }
  return entries;
}
