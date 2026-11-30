import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import { ProjectCatalogView } from '@/apps/web/marketplace/ProjectCatalogView';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const locale = query.locale === 'id' ? 'id' : 'en';
  return {
    title: locale === 'en' ? 'Vendor Project Catalog | EgvoX' : 'Katalog Project Vendor | EgvoX',
    alternates: { canonical: localePath('/marketplace/projects', locale) },
    robots: { index: false, follow: true },
  };
}

export default async function ProjectsAliasPage({ searchParams }: Props) {
  const query = await searchParams;
  return <ProjectCatalogView initialQuery={query.q || ''} />;
}
