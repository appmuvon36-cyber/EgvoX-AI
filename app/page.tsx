import type { Metadata } from 'next';
import { CorporateLandingView } from '@/apps/web/corporate-site/CorporateLandingView';
import { fetchPublishedContent } from '@/lib/server-public-content';
import { pageMetadata, seoLocale } from '@/lib/seo';

type HomeProps = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: HomeProps): Promise<Metadata> {
  const params = await searchParams;
  const locale = seoLocale(params.locale);
  const content = await fetchPublishedContent('landing_section', 'public-introduction', locale);
  const title = content?.seo_title || content?.title ||
    (locale === 'id' ? 'EgvoX — Platform Video Egocentric, Data Annotation & Dataset AI' : 'EgvoX — Egocentric Video, Data Annotation & AI Dataset Platform');
  const description = content?.seo_description || content?.summary ||
    (locale === 'id' ? 'EgvoX menghubungkan kontributor video egocentric (sudut pandang pertama), data annotator, QA specialist, vendor dataset, dan tim enterprise dalam satu platform pengumpulan data, anotasi, dan managed dataset operations.' : 'EgvoX connects egocentric (first-person) video contributors, data annotators, QA specialists, dataset vendors and enterprise teams in one platform for data collection, annotation and managed dataset operations.');
  return pageMetadata({
    path: '/', locale, title, description,
    images: content?.featured_image_url ? [content.featured_image_url] : undefined,
    keywords: locale === 'id'
      ? ['video egocentric', 'dataset video sudut pandang pertama', 'anotasi data', 'data annotation Indonesia', 'data pelatihan AI', 'QA dataset']
      : ['egocentric video', 'first-person video dataset', 'data annotation', 'video annotation services', 'AI training data', 'dataset operations'],
  });
}

export default function HomePage() {
  return <CorporateLandingView />;
}
