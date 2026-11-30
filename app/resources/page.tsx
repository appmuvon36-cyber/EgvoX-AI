import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import ResourcesView from '@/apps/web/corporate-site/ResourcesView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale !== 'id';
  const title = isEn ? 'EgvoX Resources & Help Center' : 'Resource & Pusat Bantuan EgvoX';
  const description = isEn
    ? 'Official EgvoX guides, policies and enterprise partnership information.'
    : 'Panduan resmi, kebijakan, dan informasi kemitraan enterprise EgvoX.';
  return {
    title, description,
    alternates: {
      canonical: localePath('/resources', (isEn ? 'en' : 'id')),
      languages: { 'id-ID': localePath('/resources', 'id'), 'en-US': '/resources' },
    },
    openGraph: { title, description, type: 'website', url: localePath('/resources', (isEn ? 'en' : 'id')) },
  };
}

export default function ResourcesPage() {
  return <ResourcesView />;
}
