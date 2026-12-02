import type { Metadata } from 'next';
import StatusView from '@/apps/web/corporate-site/StatusView';
import { pageMetadata, seoLocale } from '@/lib/seo';

type Props = { searchParams: Promise<{ q?: string; locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const locale = seoLocale((await searchParams).locale);
  const en = locale === 'en';
  return pageMetadata({
    path: '/status', locale,
    title: en ? 'EgvoX Service Status' : 'Status Layanan EgvoX',
    description: en ? 'Public service monitoring is not yet available; no unverified uptime or incident claims are shown.' : 'Monitoring layanan publik belum tersedia; tidak ada klaim uptime atau insiden yang belum tervalidasi.',
  });
}

export default function SystemStatusPage() {
  return <StatusView />;
}
