import type { Metadata } from 'next';
import { ProjectCatalogView } from '@/apps/web/marketplace/ProjectCatalogView';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale === 'en';
  const title = isEn ? 'Vendor Project Catalog | EgvoX' : 'Katalog Project Vendor | EgvoX';
  const description = isEn
    ? 'Browse Vendor projects approved for public discovery. Unapproved or sample business listings are not displayed.'
    : 'Jelajahi project Vendor yang disetujui untuk publik. Listing contoh atau data bisnis yang belum disetujui tidak ditampilkan.';
  return {
    title, description,
    alternates: { canonical: '/marketplace/projects?locale=' + (isEn ? 'en' : 'id'), languages: { 'id-ID': '/marketplace/projects?locale=id', 'en-US': '/marketplace/projects?locale=en' } },
    openGraph: { title, description, type: 'website', url: '/marketplace/projects?locale=' + (isEn ? 'en' : 'id') },
  };
}

export default async function MarketplaceProjectsPage({ searchParams }: Props) {
  const sp = await searchParams;
  return <ProjectCatalogView initialQuery={sp.q || ''} />;
}
