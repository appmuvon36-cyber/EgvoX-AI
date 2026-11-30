import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import { EnterprisePartnershipView } from '@/apps/web/marketplace/OnboardingViews';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale !== 'id';
  const title = isEn ? 'Enterprise Partnership Inquiry | EgvoX' : 'Permintaan Kemitraan Enterprise | EgvoX';
  const description = isEn
    ? 'Submit your organization data collection and annotation requirements to the EgvoX partnership team.'
    : 'Sampaikan kebutuhan pengumpulan dan anotasi data organisasi Anda kepada tim partnership EgvoX.';
  return {
    title, description,
    alternates: { canonical: localePath('/enterprise/partnership', (isEn ? 'en' : 'id')), languages: { 'id-ID': localePath('/enterprise/partnership', 'id'), 'en-US': '/enterprise/partnership' } },
    openGraph: { title, description, type: 'website', url: localePath('/enterprise/partnership', (isEn ? 'en' : 'id')) },
  };
}

export default function EnterprisePartnershipPage() {
  return <EnterprisePartnershipView />;
}
