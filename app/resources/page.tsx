import type { Metadata } from 'next';
import { ResourcesView } from '@/apps/web/corporate-site/ResourcesView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale === 'en';
  const title = isEn ? 'EgvoX Resources & Help Center' : 'Resource & Pusat Bantuan EgvoX';
  const description = isEn
    ? 'Official EgvoX guides, policies and enterprise partnership information.'
    : 'Panduan resmi, kebijakan, dan informasi kemitraan enterprise EgvoX.';
  return {
    title, description,
    alternates: {
      canonical: '/resources',
      languages: { 'id-ID': '/resources?locale=id', 'en-US': '/resources?locale=en' },
    },
    openGraph: { title, description, type: 'website', url: 'https://egvox.ai/resources' },
  };
}

export default function ResourcesPage() {
  return <ResourcesView />;
}
