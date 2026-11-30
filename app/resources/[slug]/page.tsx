import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { fetchPublishedContent } from '@/lib/server-public-content';

type ResourceProps = {
  params: Promise<{ slug: string }>;
  searchParams: Promise<{ locale?: string }>;
};

export async function generateMetadata({ params, searchParams }: ResourceProps): Promise<Metadata> {
  const [{ slug }, query] = await Promise.all([params, searchParams]);
  const locale = query.locale === 'id' ? 'id' : 'en';
  const content = await fetchPublishedContent('resource', slug, locale);
  if (!content) return { title: 'Resource | EgvoX', robots: { index: false, follow: false } };
  const title = content.seo_title || content.title;
  const description = content.seo_description || content.summary || content.body.slice(0, 160);
  return {
    title,
    description,
    alternates: {
      canonical: localePath('/resources/' + slug, locale),
      languages: { 'id-ID': localePath('/resources/' + slug, 'id'), 'en-US': '/resources/' + slug },
    },
    openGraph: { title, description, type: 'article', url: localePath('/resources/' + slug, locale), images: content.featured_image_url ? [content.featured_image_url] : undefined },
  };
}

export default async function PublicResourcePage({ params, searchParams }: ResourceProps) {
  const [{ slug }, query] = await Promise.all([params, searchParams]);
  const locale = query.locale === 'id' ? 'id' : 'en';
  const content = await fetchPublishedContent('resource', slug, locale);
  if (!content) notFound();
  return (
    <main className="mx-auto max-w-4xl px-4 py-12 sm:px-6 lg:px-8">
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
