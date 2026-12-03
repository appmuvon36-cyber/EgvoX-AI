// Detail-page metadata and JSON-LD built only from published API records (no price, rate or fabricated rating).
import type { Metadata } from 'next';
import { localePath } from '@/lib/locale-path';
import { SITE_URL, jsonLd, pageMetadata, type SeoLocale } from '@/lib/seo';
import { fetchPublicFreelancer, fetchPublicProject, fetchPublicService } from '@/lib/server-public-api';

const ROLE_LABEL: Record<string, { en: string; id: string }> = {
  freelancer_contributor: { en: 'Egocentric Video Contributor', id: 'Kontributor Video Egocentric' },
  freelancer_annotator: { en: 'Data Annotator', id: 'Data Annotator' },
  freelancer_qa_specialist: { en: 'QA Specialist', id: 'QA Specialist' },
};
const roleLabel = (role: string, locale: SeoLocale) => ROLE_LABEL[role]?.[locale] || 'Freelancer';
const clip = (text: string, n = 158) => { const t = (text || '').replace(/\s+/g, ' ').trim(); return t.length > n ? t.slice(0, n - 1).trimEnd() + '…' : t; };
const unavailable = (locale: SeoLocale): Metadata => ({ title: locale === 'id' ? 'Listing tidak tersedia | EgvoX' : 'Listing unavailable | EgvoX', robots: { index: false, follow: true } });

const crumbs = (locale: SeoLocale, items: [string, string][]) => ({
  '@type': 'BreadcrumbList',
  itemListElement: items.map(([name, path], i) => ({ '@type': 'ListItem', position: i + 1, name, item: SITE_URL + localePath(path, locale) })),
});

export const JsonLd = ({ data }: { data: unknown }) => <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: jsonLd(data) }} />;

export async function serviceMetadata(slug: string, locale: SeoLocale): Promise<Metadata> {
  const s = await fetchPublicService(slug);
  if (!s) return unavailable(locale);
  const role = roleLabel(s.role_id, locale);
  return pageMetadata({
    path: '/services/' + slug, locale,
    title: `${s.title} — ${role} | EgvoX`,
    description: clip(s.summary || (locale === 'id' ? `${role} di EgvoX.` : `${role} on EgvoX.`)),
    keywords: [role, ...(s.capability_tags || [])].slice(0, 12),
  });
}

export async function serviceJsonLd(slug: string, locale: SeoLocale) {
  const s = await fetchPublicService(slug);
  if (!s) return null;
  const path = '/services/' + slug;
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'Service', name: s.title, description: s.summary, serviceType: roleLabel(s.role_id, 'en'),
        url: SITE_URL + localePath(path, locale), areaServed: s.country_code ? { '@type': 'Country', name: s.country_code } : undefined,
        provider: { '@type': 'Person', name: s.public_handle, url: SITE_URL + localePath('/freelancers/' + s.public_handle, locale) },
        broker: { '@id': SITE_URL + '/#organization' }, keywords: (s.capability_tags || []).join(', ') || undefined,
      },
      crumbs(locale, [['EgvoX', '/'], [locale === 'id' ? 'Layanan Freelancer' : 'Freelancer Services', '/marketplace/services'], [s.title, path]]),
    ],
  };
}

export async function projectMetadata(slug: string, locale: SeoLocale): Promise<Metadata> {
  const p = await fetchPublicProject(slug);
  if (!p) return unavailable(locale);
  return pageMetadata({
    path: '/marketplace/projects/' + slug, locale,
    title: `${p.title} — ${p.activity_category} | EgvoX`,
    description: clip(p.summary || (locale === 'id' ? `Project ${p.activity_category} oleh ${p.vendor_name}.` : `${p.activity_category} project by ${p.vendor_name}.`)),
    keywords: [p.activity_category, 'egocentric video', locale === 'id' ? 'pengumpulan data' : 'data collection'],
  });
}

export async function projectJsonLd(slug: string, locale: SeoLocale) {
  const p = await fetchPublicProject(slug);
  if (!p) return null;
  const path = '/marketplace/projects/' + slug;
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'CreativeWork', name: p.title, description: p.summary, genre: p.activity_category, url: SITE_URL + localePath(path, locale),
        datePublished: p.published_at || undefined, expires: p.deadline || undefined,
        creator: { '@type': 'Organization', name: p.vendor_name, address: p.vendor_country ? { '@type': 'PostalAddress', addressCountry: p.vendor_country } : undefined },
        publisher: { '@id': SITE_URL + '/#organization' },
      },
      crumbs(locale, [['EgvoX', '/'], [locale === 'id' ? 'Project Vendor' : 'Vendor Projects', '/marketplace/projects'], [p.title, path]]),
    ],
  };
}

export async function freelancerMetadata(handle: string, locale: SeoLocale): Promise<Metadata> {
  const f = await fetchPublicFreelancer(handle);
  if (!f) return unavailable(locale);
  return pageMetadata({
    path: '/freelancers/' + handle, locale, type: 'profile',
    title: `${f.profile.public_handle} — ${f.profile.headline || 'Freelancer'} | EgvoX`,
    description: clip(f.profile.biography || f.profile.headline),
  });
}

export async function freelancerJsonLd(handle: string, locale: SeoLocale) {
  const f = await fetchPublicFreelancer(handle);
  if (!f) return null;
  const path = '/freelancers/' + handle;
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'ProfilePage', url: SITE_URL + localePath(path, locale),
        mainEntity: {
          '@type': 'Person', name: f.profile.public_handle, alternateName: f.profile.public_handle, description: f.profile.headline,
          address: f.profile.country_code ? { '@type': 'PostalAddress', addressCountry: f.profile.country_code } : undefined,
          knowsAbout: f.services.map((s) => s.title),
        },
      },
      crumbs(locale, [['EgvoX', '/'], [locale === 'id' ? 'Layanan Freelancer' : 'Freelancer Services', '/marketplace/services'], [f.profile.public_handle, path]]),
    ],
  };
}

/** CollectionPage + BreadcrumbList for public catalog pages (no item counts or prices; the list itself is live). */
export function catalogJsonLd(locale: SeoLocale, path: string, name: string, description: string) {
  return {
    '@context': 'https://schema.org',
    '@graph': [
      {
        '@type': 'CollectionPage', '@id': SITE_URL + localePath(path, locale) + '#page', url: SITE_URL + localePath(path, locale),
        name, description, inLanguage: locale, isPartOf: { '@id': SITE_URL + '/#website' }, publisher: { '@id': SITE_URL + '/#organization' },
      },
      crumbs(locale, [['EgvoX', '/'], ['Marketplace', '/marketplace'], [name, path]]),
    ],
  };
}
