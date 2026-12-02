import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { fetchPublishedContent } from '@/lib/server-public-content';
import { SITE_URL, jsonLd, pageMetadata, seoLocale } from '@/lib/seo';
import { localePath } from '@/lib/locale-path';

type ResourceProps = {
  params: Promise<{ slug: string }>;
  searchParams: Promise<{ locale?: string }>;
};

export async function generateMetadata({ params, searchParams }: ResourceProps): Promise<Metadata> {
  const [{ slug }, query] = await Promise.all([params, searchParams]);
  const locale = seoLocale(query.locale);
  const content = await fetchPublishedContent('resource', slug, locale);
  if (!content) return { title: 'Resource | EgvoX', robots: { index: false, follow: false } };
  const title = content.seo_title || content.title;
  const description = content.seo_description || content.summary || content.body.slice(0, 160);
  return pageMetadata({
    path: '/resources/' + slug, locale, title, description, type: 'article',
    images: content.featured_image_url ? [content.featured_image_url] : undefined,
  });
}

export default async function PublicResourcePage({ params, searchParams }: ResourceProps) {
  const [{ slug }, query] = await Promise.all([params, searchParams]);
  const locale = seoLocale(query.locale);
  const content = await fetchPublishedContent('resource', slug, locale);
  if (!content) notFound();
  const url = SITE_URL + localePath('/resources/' + slug, locale);
  const ld = jsonLd({
    '@context': 'https://schema.org',
    '@graph': [
      { '@type': 'Article', headline: content.title, description: content.summary || undefined, inLanguage: content.locale,
        image: content.featured_image_url || undefined, dateModified: content.updated_at, mainEntityOfPage: url,
        publisher: { '@id': SITE_URL + '/#organization' } },
      { '@type': 'BreadcrumbList', itemListElement: [
        { '@type': 'ListItem', position: 1, name: 'EgvoX', item: SITE_URL + localePath('/', locale) },
        { '@type': 'ListItem', position: 2, name: locale === 'id' ? 'Resource' : 'Resources', item: SITE_URL + localePath('/resources', locale) },
        { '@type': 'ListItem', position: 3, name: content.title, item: url },
      ] },
    ],
  });
  return (
    <main className="mx-auto max-w-4xl px-4 py-12 sm:px-6 lg:px-8">
      <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: ld }} />
      <article className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-10">
        <p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">EgvoX Resources · {content.locale.toUpperCase()}</p>
        {content.featured_image_url && <img src={content.featured_image_url} alt={content.title} className="mt-4 max-h-80 w-full rounded-xl object-cover" />}
        <h1 className="mt-3 text-3xl font-bold text-[var(--egvox-text-primary)]">{content.title}</h1>
        {content.summary && <p className="mt-3 text-base text-[var(--egvox-text-secondary)]">{content.summary}</p>}
        <div className="mt-8 whitespace-pre-wrap text-sm leading-7 text-[var(--egvox-text-secondary)]">{content.body}</div>
      </article>
    </main>
  );
}
