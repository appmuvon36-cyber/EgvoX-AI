import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import { FreelancerCatalogView } from '@/apps/web/marketplace/FreelancerCatalogView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale !== 'id';
  const title = isEn ? 'Freelancer Services Catalog | EgvoX' : 'Katalog Layanan Freelancer | EgvoX';
  const description = isEn
    ? 'Explore Freelancer capability listings approved for public discovery. No sample profiles or unverified portfolios are shown.'
    : 'Jelajahi capability Freelancer yang disetujui untuk publik. Profil contoh dan portfolio yang belum diverifikasi tidak ditampilkan.';
  return {
    title, description,
    alternates: { canonical: localePath('/marketplace/services', (isEn ? 'en' : 'id')), languages: { 'id-ID': localePath('/marketplace/services', 'id'), 'en-US': '/marketplace/services' } },
    openGraph: { title, description, type: 'website', url: localePath('/marketplace/services', (isEn ? 'en' : 'id')) },
  };
}

export default function MarketplaceServicesPage() {
  return <FreelancerCatalogView />;
}
