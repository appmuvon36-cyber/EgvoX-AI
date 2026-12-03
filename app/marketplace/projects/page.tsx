import type { Metadata } from 'next';
import { ProjectCatalogView } from '@/apps/web/marketplace/ProjectCatalogView';
import { pageMetadata, seoLocale } from '@/lib/seo';
import { JsonLd, catalogJsonLd } from '@/lib/seo-detail';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

const copy = (en: boolean) => ({
  title: en ? 'Egocentric Video Data Collection Projects | EgvoX' : 'Project Pengumpulan Data Video Egocentric | EgvoX',
  description: en ? 'Browse verified vendor projects for egocentric video data collection and annotation. Search by country, activity category and open applications.' : 'Jelajahi project vendor terverifikasi untuk pengumpulan dan anotasi data video egocentric. Cari berdasarkan negara, kategori aktivitas, dan pendaftaran yang masih dibuka.',
});

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/marketplace/projects', locale,
    title: copy(en).title,
    description: copy(en).description,
    keywords: en ? ['data collection projects', 'egocentric video jobs', 'video annotation projects', 'first-person video dataset'] : ['project pengumpulan data', 'pekerjaan video egocentric', 'project anotasi video', 'dataset video sudut pandang pertama'],
  });
}

export default async function MarketplaceProjectsPage({ searchParams }: Props) {
  const sp = await searchParams;
  const locale = seoLocale(sp.locale);
  const c = copy(locale === 'en');
  return <><JsonLd data={catalogJsonLd(locale, '/marketplace/projects', c.title.replace(/ \| EgvoX$/, ''), c.description)} /><ProjectCatalogView initialQuery={sp.q || ''} /></>;
}
