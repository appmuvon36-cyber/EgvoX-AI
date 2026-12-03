import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { LEGAL_PAGES, fetchLegal, type LegalSlug } from '@/lib/legal';
import { localePath } from '@/lib/locale-path';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { params: Promise<{ slug: string }>; searchParams: Promise<{ locale?: string }> };
const isSlug = (s: string): s is LegalSlug => s in LEGAL_PAGES;

export async function generateMetadata({ params, searchParams }: Props): Promise<Metadata> {
  const [{ slug }, q] = await Promise.all([params, searchParams]);
  if (!isSlug(slug)) return { robots: { index: false, follow: false } };
  const locale = seoLocale(q.locale);
  const doc = await fetchLegal(slug, locale);
  const name = LEGAL_PAGES[slug][locale];
  if (!doc) return { title: `${name} | EgvoX`, robots: { index: false, follow: true } };
  return pageMetadata({ path: '/legal/' + slug, locale, title: `${doc.title} | EgvoX`, description: `${name} — EgvoX (version ${doc.version}).`, type: 'article' });
}

export default async function LegalPage({ params, searchParams }: Props) {
  const [{ slug }, q] = await Promise.all([params, searchParams]);
  if (!isSlug(slug)) notFound();
  const locale = seoLocale(q.locale);
  const id = locale === 'id';
  const doc = await fetchLegal(slug, locale);
  const name = LEGAL_PAGES[slug][locale];
  return (
    <div className="mx-auto max-w-4xl px-4 py-12 sm:px-6 lg:px-8">
      <article className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-6 sm:p-10">
        <p className="text-xs font-semibold uppercase tracking-wide text-[#027F86]">EgvoX · {id ? 'Legal' : 'Legal'}</p>
        {doc ? <>
          <h1 className="mt-3 text-3xl font-bold text-[var(--egvox-text-primary)]">{doc.title}</h1>
          <p className="mt-2 text-xs text-[var(--egvox-text-muted)]">
            {id ? 'Versi' : 'Version'} {doc.version} · {id ? 'Diterbitkan' : 'Published'} {new Date(doc.published_at).toISOString().slice(0, 10)}
            {doc.locale !== locale ? ` · ${id ? 'Tersedia dalam bahasa' : 'Available in'} ${doc.locale.toUpperCase()}` : ''}
          </p>
          <div className="mt-8 whitespace-pre-wrap text-sm leading-7 text-[var(--egvox-text-secondary)]">{doc.body}</div>
        </> : <>
          <h1 className="mt-3 text-3xl font-bold text-[var(--egvox-text-primary)]">{name}</h1>
          <p className="mt-4 text-sm text-[var(--egvox-text-secondary)]">
            {id ? 'Dokumen ini belum diterbitkan. Versi resmi akan tampil di sini setelah disetujui dan diterbitkan oleh tim legal EgvoX.'
              : 'This document has not been published yet. The official version will appear here once it is approved and published by the EgvoX legal team.'}
          </p>
        </>}
        <nav className="mt-10 flex flex-wrap gap-3 border-t border-[var(--egvox-border-default)] pt-6 text-sm">
          {(Object.keys(LEGAL_PAGES) as LegalSlug[]).filter((s) => s !== slug).map((s) => (
            <Link key={s} href={localePath('/legal/' + s, locale)} className="text-[#027F86] hover:underline">{LEGAL_PAGES[s][locale]}</Link>
          ))}
        </nav>
      </article>
    </div>
  );
}
