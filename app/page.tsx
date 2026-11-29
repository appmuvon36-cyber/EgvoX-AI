import type { Metadata } from 'next';
import { CorporateLandingView } from '@/apps/web/corporate-site/CorporateLandingView';
import { fetchPublishedContent } from '@/lib/server-public-content';

type HomeProps = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: HomeProps): Promise<Metadata> {
  const params = await searchParams;
  const locale = params.locale === 'en' ? 'en' : 'id';
  const content = await fetchPublishedContent('landing_section', 'public-introduction', locale);
  const title = content?.seo_title || content?.title ||
    (locale === 'id' ? 'EgvoX — Jaringan Data Pengalaman Manusia' : 'EgvoX — The Human Experience Data Network');
  const description = content?.seo_description || content?.summary ||
    (locale === 'id' ? 'Marketplace dan managed data operations untuk pengumpulan video egocentric dan anotasi manusia.' : 'Marketplace and managed data operations for egocentric video collection and human annotation.');
  return {
    title,
    description,
    alternates: {
      canonical: '/?locale=' + locale,
      languages: { 'id-ID': '/?locale=id', 'en-US': '/?locale=en' },
    },
    openGraph: { title, description, type: 'website', url: '/?locale=' + locale, images: content?.featured_image_url ? [content.featured_image_url] : undefined },
  };
}

export default function HomePage() {
  return <CorporateLandingView />;
}
