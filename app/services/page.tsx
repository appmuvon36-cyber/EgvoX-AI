import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import { FreelancerCatalogView } from '@/apps/web/marketplace/FreelancerCatalogView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const locale = query.locale === 'id' ? 'id' : 'en';
  return {
    title: locale === 'en' ? 'Freelancer Services Catalog | EgvoX' : 'Katalog Layanan Freelancer | EgvoX',
    alternates: { canonical: localePath('/marketplace/services', locale) },
    robots: { index: false, follow: true },
  };
}

export default function ServicesAliasPage() {
  return <FreelancerCatalogView />;
}
