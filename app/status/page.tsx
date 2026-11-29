import type { Metadata } from 'next';
import StatusView from '@/apps/web/corporate-site/StatusView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale === 'en';
  const title = isEn ? 'EgvoX Service Status' : 'Status Layanan EgvoX';
  const description = isEn
    ? 'Public service monitoring is not yet available; no unverified uptime or incident claims are shown.'
    : 'Monitoring layanan publik belum tersedia; tidak ada klaim uptime atau insiden yang belum tervalidasi.';
  return {
    title, description,
    alternates: {
      canonical: '/status?locale=' + (isEn ? 'en' : 'id'),
      languages: { 'id-ID': '/status?locale=id', 'en-US': '/status?locale=en' },
    },
    openGraph: { title, description, type: 'website', url: '/status?locale=' + (isEn ? 'en' : 'id') },
  };
}

export default function SystemStatusPage() {
  return <StatusView />;
}
