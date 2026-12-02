import type { Metadata } from 'next';
import ResourcesView from '@/apps/web/corporate-site/ResourcesView';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/resources', locale,
    title: en ? 'EgvoX Resources & Help Center' : 'Resource & Pusat Bantuan EgvoX',
    description: en ? 'Official EgvoX guides on egocentric video capture, data annotation, QA, policies and enterprise partnership.' : 'Panduan resmi EgvoX tentang perekaman video egocentric, data annotation, QA, kebijakan, dan kemitraan enterprise.',
  });
}

export default function ResourcesPage() {
  return <ResourcesView />;
}
