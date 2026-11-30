import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import { MarketplaceHomeView } from '@/apps/web/marketplace/MarketplaceHomeView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale !== 'id';
  const title = isEn ? 'EgvoX Public Marketplace' : 'Marketplace Publik EgvoX';
  const description = isEn
    ? 'Explore EgvoX public Vendor project and Freelancer service catalog previews. Only approved public listings are displayed.'
    : 'Jelajahi preview katalog project Vendor dan layanan Freelancer EgvoX. Hanya listing publik yang telah disetujui yang ditampilkan.';
  return {
    title, description,
    alternates: { canonical: localePath('/marketplace', (isEn ? 'en' : 'id')), languages: { 'id-ID': localePath('/marketplace', 'id'), 'en-US': '/marketplace' } },
    openGraph: { title, description, type: 'website', url: localePath('/marketplace', (isEn ? 'en' : 'id')) },
  };
}

export default function MarketplacePage() {
  return <MarketplaceHomeView />;
}
