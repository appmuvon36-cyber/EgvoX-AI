import type { MetadataRoute } from 'next';
import { fetchPublishedContentList } from '@/lib/server-public-content';

export const dynamic = 'force-dynamic';

export default async function sitemap(): Promise<MetadataRoute.Sitemap> {
  const base = (process.env.NEXT_PUBLIC_SITE_URL || 'https://egvox.ai').replace(/\/$/, '');
  const staticRoutes = [
    '/', '/marketplace', '/marketplace/projects', '/marketplace/services',
    '/enterprise/partnership', '/resources', '/status',
  ];
  const entries: MetadataRoute.Sitemap = staticRoutes.map((path) => ({
    url: base + path,
    alternates: {
      languages: {
        'id-ID': base + path + '?locale=id',
        'en-US': base + path + '?locale=en',
      },
    },
    changeFrequency: path === '/' ? 'weekly' : 'monthly',
    priority: path === '/' ? 1 : 0.6,
  }));
  for (const locale of ['id', 'en'] as const) {
    const resources = await fetchPublishedContentList('resource', locale);
    for (const item of resources) {
      entries.push({
        url: base + '/resources/' + encodeURIComponent(item.slug) + '?locale=' + locale,
        lastModified: item.updated_at,
        alternates: {
          languages: {
            'id-ID': base + '/resources/' + encodeURIComponent(item.slug) + '?locale=id',
            'en-US': base + '/resources/' + encodeURIComponent(item.slug) + '?locale=en',
          },
        },
        changeFrequency: 'monthly',
        priority: 0.5,
      });
    }
  }
  return entries;
}
