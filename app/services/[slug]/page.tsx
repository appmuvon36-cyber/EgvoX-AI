import type { Metadata } from 'next';
import { FreelancerServiceDetailView } from '@/apps/web/marketplace/FreelancerServiceDetailView';
import { JsonLd, serviceMetadata, serviceJsonLd } from '@/lib/seo-detail';
import { seoLocale } from '@/lib/seo';

type Props = { params: Promise<{ slug: string }>; searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ params, searchParams }: Props): Promise<Metadata> {
  const [{ slug }, q] = await Promise.all([params, searchParams]);
  return serviceMetadata(slug, seoLocale(q.locale));
}

export default async function Page({ params, searchParams }: Props) {
  const [{ slug }, q] = await Promise.all([params, searchParams]);
  const ld = await serviceJsonLd(slug, seoLocale(q.locale));
  return (
    <>
      {ld && <JsonLd data={ld} />}
      <FreelancerServiceDetailView slug={slug} />
    </>
  );
}
