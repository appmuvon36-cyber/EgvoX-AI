import type { Metadata } from 'next';
import { EnterprisePartnershipView } from '@/apps/web/marketplace/OnboardingViews';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/enterprise/partnership', locale,
    title: en ? 'Enterprise Egocentric Video Datasets & Managed Annotation | EgvoX' : 'Dataset Video Egocentric Enterprise & Managed Annotation | EgvoX',
    description: en ? 'Tell the EgvoX team about your first-person video dataset, annotation and QA requirements. Managed collection with consent, rights and quality controls.' : 'Sampaikan kebutuhan dataset video sudut pandang pertama, anotasi, dan QA organisasi Anda kepada tim EgvoX. Pengumpulan terkelola dengan kontrol consent, hak, dan kualitas.',
    keywords: en ? ['enterprise video dataset', 'managed data annotation', 'egocentric dataset provider', 'custom AI training data'] : ['dataset video enterprise', 'managed data annotation', 'penyedia dataset egocentric', 'data pelatihan AI kustom'],
  });
}

export default function EnterprisePartnershipPage() {
  return <EnterprisePartnershipView />;
}
