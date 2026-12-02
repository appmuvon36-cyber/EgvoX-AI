import type { Metadata } from 'next';
import { MarketplaceHomeView } from '@/apps/web/marketplace/MarketplaceHomeView';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/marketplace', locale,
    title: en ? 'EgvoX Marketplace — Egocentric Video & Data Annotation Talent' : 'Marketplace EgvoX — Talenta Video Egocentric & Data Annotation',
    description: en ? 'Discover approved freelancers for egocentric (first-person) video capture, data annotation and QA, plus verified vendor data-collection projects. Search by country and activity.' : 'Temukan freelancer terverifikasi untuk perekaman video egocentric (sudut pandang pertama), data annotation dan QA, serta project pengumpulan data dari vendor terverifikasi. Cari berdasarkan negara dan aktivitas.',
    keywords: en ? ['egocentric video', 'first-person video', 'data annotation', 'video annotation', 'AI training data', 'dataset marketplace'] : ['video egocentric', 'video sudut pandang pertama', 'anotasi data', 'data annotation', 'data pelatihan AI', 'marketplace dataset'],
  });
}

export default function MarketplacePage() {
  return <MarketplaceHomeView />;
}
