// SEO helpers (EN at the root, ID under /id — ADR-0003). Every indexable page declares its own canonical, hreflang
// alternates (en, id, x-default) and localized Open Graph data; nothing inherits the home page canonical.
import type { Metadata } from 'next';
import { localePath, type SiteLocale } from '@/lib/locale-path';

export const SITE_URL = (process.env.NEXT_PUBLIC_SITE_URL || 'https://egvox.com').replace(/\/$/, '');
export const SITE_NAME = 'EgvoX';
export const DEFAULT_OG_IMAGE = '/opengraph-image';

export type SeoLocale = SiteLocale;
export const seoLocale = (value?: string | null): SeoLocale => (value === 'id' ? 'id' : 'en');

export function languageAlternates(path: string) {
  return { en: localePath(path, 'en'), id: localePath(path, 'id'), 'x-default': localePath(path, 'en') };
}

export function pageMetadata(o: {
  path: string; locale: SeoLocale; title: string; description: string; index?: boolean;
  images?: string[]; type?: 'website' | 'article' | 'profile'; keywords?: string[]; canonicalPath?: string;
}): Metadata {
  const canonical = localePath(o.canonicalPath || o.path, o.locale);
  const index = o.index !== false;
  const images = o.images?.length ? o.images : [DEFAULT_OG_IMAGE];
  return {
    title: o.title,
    description: o.description,
    keywords: o.keywords,
    alternates: { canonical, languages: languageAlternates(o.canonicalPath || o.path) },
    robots: index ? { index: true, follow: true, googleBot: { index: true, follow: true, 'max-image-preview': 'large', 'max-snippet': -1, 'max-video-preview': -1 } } : { index: false, follow: false },
    openGraph: {
      title: o.title, description: o.description, url: canonical, siteName: SITE_NAME, type: o.type || 'website',
      locale: o.locale === 'id' ? 'id_ID' : 'en_US', alternateLocale: o.locale === 'id' ? ['en_US'] : ['id_ID'],
      images,
    },
    twitter: { card: 'summary_large_image', title: o.title, description: o.description, images },
  };
}

export const noIndex = (title: string): Metadata => ({ title, robots: { index: false, follow: false } });

/** Serialises JSON-LD safely for a <script type="application/ld+json"> tag (no </script> break-out). */
export function jsonLd(data: unknown): string {
  return JSON.stringify(data).replace(/</g, '\\u003c').replace(/>/g, '\\u003e').replace(/&/g, '\\u0026');
}

export const absolute = (path: string) => SITE_URL + path;
