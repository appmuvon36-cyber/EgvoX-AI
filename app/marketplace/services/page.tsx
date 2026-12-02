import type { Metadata } from 'next';
import { FreelancerCatalogView } from '@/apps/web/marketplace/FreelancerCatalogView';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/marketplace/services', locale,
    title: en ? 'Hire Egocentric Video Contributors, Data Annotators & QA Specialists | EgvoX' : 'Rekrut Kontributor Video Egocentric, Data Annotator & QA Specialist | EgvoX',
    description: en ? 'Browse approved freelancer capability listings for first-person video capture, video annotation and quality assurance. Filter by country, activity, device, mounting and annotation tool.' : 'Jelajahi capability freelancer yang disetujui untuk perekaman video sudut pandang pertama, anotasi video, dan quality assurance. Filter berdasarkan negara, aktivitas, perangkat, mounting, dan tools anotasi.',
    keywords: en ? ['hire video annotators', 'egocentric video contributors', 'POV video capture', 'data labeling freelancers', 'QA specialists'] : ['rekrut annotator', 'kontributor video egocentric', 'perekaman video POV', 'freelancer pelabelan data', 'QA specialist'],
  });
}

export default function MarketplaceServicesPage() {
  return <FreelancerCatalogView />;
}
