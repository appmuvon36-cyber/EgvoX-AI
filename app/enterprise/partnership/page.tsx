import type { Metadata } from 'next';
import { EnterprisePartnershipView } from '@/apps/web/marketplace/OnboardingViews';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale === 'en';
  const title = isEn ? 'Enterprise Partnership Inquiry | EgvoX' : 'Permintaan Kemitraan Enterprise | EgvoX';
  const description = isEn
    ? 'Submit your organization data collection and annotation requirements to the EgvoX partnership team.'
    : 'Sampaikan kebutuhan pengumpulan dan anotasi data organisasi Anda kepada tim partnership EgvoX.';
  return {
    title, description,
    alternates: { canonical: '/enterprise/partnership?locale=' + (isEn ? 'en' : 'id'), languages: { 'id-ID': '/enterprise/partnership?locale=id', 'en-US': '/enterprise/partnership?locale=en' } },
    openGraph: { title, description, type: 'website', url: '/enterprise/partnership?locale=' + (isEn ? 'en' : 'id') },
  };
}

export default function EnterprisePartnershipPage() {
  return <EnterprisePartnershipView />;
}
