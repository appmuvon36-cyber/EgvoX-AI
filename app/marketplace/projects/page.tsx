import type { Metadata } from 'next';
import { ProjectCatalogView } from '@/apps/web/marketplace/ProjectCatalogView';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/marketplace/projects', locale,
    title: en ? 'Egocentric Video Data Collection Projects | EgvoX' : 'Project Pengumpulan Data Video Egocentric | EgvoX',
    description: en ? 'Browse verified vendor projects for egocentric video data collection and annotation. Search by country, activity category and open applications.' : 'Jelajahi project vendor terverifikasi untuk pengumpulan dan anotasi data video egocentric. Cari berdasarkan negara, kategori aktivitas, dan pendaftaran yang masih dibuka.',
    keywords: en ? ['data collection projects', 'egocentric video jobs', 'video annotation projects', 'first-person video dataset'] : ['project pengumpulan data', 'pekerjaan video egocentric', 'project anotasi video', 'dataset video sudut pandang pertama'],
  });
}

export default async function MarketplaceProjectsPage({ searchParams }: Props) {
  const sp = await searchParams;
  return <ProjectCatalogView initialQuery={sp.q || ''} />;
}
