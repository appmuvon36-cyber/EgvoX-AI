import type { Metadata } from 'next';
import { FreelancerCatalogView } from '@/apps/web/marketplace/FreelancerCatalogView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale === 'en';
  const title = isEn ? 'Freelancer Services Catalog | EgvoX' : 'Katalog Layanan Freelancer | EgvoX';
  const description = isEn
    ? 'Explore Freelancer capability listings approved for public discovery. No sample profiles or unverified portfolios are shown.'
    : 'Jelajahi capability Freelancer yang disetujui untuk publik. Profil contoh dan portfolio yang belum diverifikasi tidak ditampilkan.';
  return {
    title, description,
    alternates: { canonical: '/marketplace/services?locale=' + (isEn ? 'en' : 'id'), languages: { 'id-ID': '/marketplace/services?locale=id', 'en-US': '/marketplace/services?locale=en' } },
    openGraph: { title, description, type: 'website', url: '/marketplace/services?locale=' + (isEn ? 'en' : 'id') },
  };
}

export default function MarketplaceServicesPage() {
  return <FreelancerCatalogView />;
}
