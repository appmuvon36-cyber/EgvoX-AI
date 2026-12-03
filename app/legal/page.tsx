import type { Metadata } from 'next';
import Link from 'next/link';
import { LEGAL_PAGES, fetchLegal, type LegalSlug } from '@/lib/legal';
import { localePath } from '@/lib/locale-path';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  return pageMetadata({
    path: '/legal', locale,
    title: locale === 'id' ? 'Legal: Privasi & Ketentuan | EgvoX' : 'Legal: Privacy & Terms | EgvoX',
    description: locale === 'id' ? 'Pemberitahuan privasi dan ketentuan penggunaan EgvoX untuk freelancer, recruiter, dan organisasi.' : 'EgvoX privacy notice and terms for freelancers, recruiters and organizations.',
  });
}

export default async function LegalIndex({ searchParams }: Props) {
  const locale = seoLocale((await searchParams).locale);
  const id = locale === 'id';
  const slugs = Object.keys(LEGAL_PAGES) as LegalSlug[];
  const docs = await Promise.all(slugs.map((s) => fetchLegal(s, locale)));
  return (
    <div className="mx-auto max-w-4xl px-4 py-12 sm:px-6 lg:px-8">
      <h1 className="text-3xl font-bold text-[var(--egvox-text-primary)]">{id ? 'Privasi & Ketentuan' : 'Privacy & Terms'}</h1>
      <ul className="mt-6 grid gap-3 sm:grid-cols-2">
        {slugs.map((s, i) => (
          <li key={s}>
            <Link href={localePath('/legal/' + s, locale)} className="block rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5 hover:border-[#027F86]">
              <p className="font-semibold text-[var(--egvox-text-primary)]">{LEGAL_PAGES[s][locale]}</p>
              <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">
                {docs[i] ? `${id ? 'Versi' : 'Version'} ${docs[i]!.version}` : (id ? 'Belum diterbitkan' : 'Not yet published')}
              </p>
            </Link>
          </li>
        ))}
      </ul>
    </div>
  );
}
