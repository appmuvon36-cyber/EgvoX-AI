import { localePath } from '@/lib/locale-path';
import type { Metadata } from 'next';
import StatusView from '@/apps/web/corporate-site/StatusView';

type Props = { searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ searchParams }: Props): Promise<Metadata> {
  const query = await searchParams;
  const isEn = query.locale !== 'id';
  const title = isEn ? 'EgvoX Service Status' : 'Status Layanan EgvoX';
  const description = isEn
    ? 'Public service monitoring is not yet available; no unverified uptime or incident claims are shown.'
    : 'Monitoring layanan publik belum tersedia; tidak ada klaim uptime atau insiden yang belum tervalidasi.';
  return {
    title, description,
    alternates: {
      canonical: localePath('/status', (isEn ? 'en' : 'id')),
      languages: { 'id-ID': localePath('/status', 'id'), 'en-US': '/status' },
    },
    openGraph: { title, description, type: 'website', url: localePath('/status', (isEn ? 'en' : 'id')) },
  };
}

export default function SystemStatusPage() {
  return <StatusView />;
}
