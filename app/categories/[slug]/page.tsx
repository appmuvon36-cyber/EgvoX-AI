import type { Metadata } from 'next';
import { notFound, permanentRedirect } from 'next/navigation';
import { ProjectCatalogView } from '@/apps/web/marketplace/ProjectCatalogView';
import { ACTIVITY_CATEGORIES } from '@/lib/catalog-data';
import { localePath } from '@/lib/locale-path';
import { SITE_URL, pageMetadata, seoLocale, type SeoLocale } from '@/lib/seo';
import { JsonLd } from '@/lib/seo-detail';
import { fetchTaxonomy } from '@/lib/server-public-api';

// Category landing pages are driven by the approved activity taxonomy (GET /global/activity-taxonomy). Older short slugs
// redirect permanently to their taxonomy slug; inactive (sensitive) domains render an honest, non-indexed empty catalog.
const LEGACY: Record<string, string> = {
  automotive: 'automotive-mechanical', manufacturing: 'manufacturing-assembly', retail: 'retail-store-operations',
  warehouse: 'warehouse-logistics', household: 'household-activities', cooking: 'food-preparation-kitchen',
  office: 'office-professional-tasks', healthcare: 'healthcare-clinical',
};

type Props = { params: Promise<{ slug: string }>; searchParams: Promise<{ locale?: string }> };

async function resolve(slug: string) {
  const domains = await fetchTaxonomy();
  const domain = domains.find((d) => d.slug === slug);
  if (domain) return { kind: 'domain' as const, domain };
  const target = LEGACY[slug];
  if (target && domains.some((d) => d.slug === target)) return { kind: 'redirect' as const, target };
  const legacy = ACTIVITY_CATEGORIES.find((c) => c.slug === slug);
  return legacy ? { kind: 'legacy' as const, legacy } : null;
}

const copy = (name: string, locale: SeoLocale) => locale === 'id'
  ? { title: `Project & Data Video Egocentric ${name} | EgvoX`, description: `Jelajahi project pengumpulan data video egocentric (sudut pandang pertama) kategori ${name} dari vendor terverifikasi di EgvoX. Filter berdasarkan negara dan status pendaftaran.` }
  : { title: `${name} Egocentric Video Data Projects | EgvoX`, description: `Browse verified vendor projects collecting egocentric (first-person) ${name.toLowerCase()} video data on EgvoX. Filter by country and open applications.` };

export async function generateMetadata({ params, searchParams }: Props): Promise<Metadata> {
  const [{ slug }, q] = await Promise.all([params, searchParams]);
  const locale = seoLocale(q.locale);
  const r = await resolve(slug);
  if (!r || r.kind === 'redirect') return { robots: { index: false, follow: true } };
  if (r.kind === 'legacy') return { title: (locale === 'id' ? r.legacy.nameId : r.legacy.nameEn) + ' | EgvoX', robots: { index: false, follow: true } };
  const name = locale === 'id' ? r.domain.label_id : r.domain.label_en;
  return pageMetadata({ path: '/categories/' + slug, locale, ...copy(name, locale), keywords: [name, ...r.domain.children.slice(0, 8).map((c) => (locale === 'id' ? c.label_id : c.label_en))] });
}

export default async function CategoryDetailPage({ params, searchParams }: Props) {
  const [{ slug }, q] = await Promise.all([params, searchParams]);
  const locale = seoLocale(q.locale);
  const r = await resolve(slug);
  if (!r) notFound();
  if (r.kind === 'redirect') permanentRedirect(localePath('/categories/' + r.target, locale));
  if (r.kind === 'legacy') return <ProjectCatalogView initialCategory={r.legacy.nameEn} />;
  const name = locale === 'id' ? r.domain.label_id : r.domain.label_en;
  const path = '/categories/' + slug;
  const ld = {
    '@context': 'https://schema.org',
    '@graph': [
      { '@type': 'CollectionPage', name: copy(name, locale).title, description: copy(name, locale).description, url: SITE_URL + localePath(path, locale),
        inLanguage: locale, isPartOf: { '@id': SITE_URL + '/#website' },
        about: { '@type': 'Thing', name: r.domain.label_en, alternateName: r.domain.label_id } },
      { '@type': 'BreadcrumbList', itemListElement: [
        { '@type': 'ListItem', position: 1, name: 'EgvoX', item: SITE_URL + localePath('/', locale) },
        { '@type': 'ListItem', position: 2, name: locale === 'id' ? 'Project Vendor' : 'Vendor Projects', item: SITE_URL + localePath('/marketplace/projects', locale) },
        { '@type': 'ListItem', position: 3, name, item: SITE_URL + localePath(path, locale) },
      ] },
    ],
  };
  return (
    <>
      <JsonLd data={ld} />
      <ProjectCatalogView initialCategory={r.domain.label_en} />
    </>
  );
}
