import type { Metadata } from 'next';
import { FreelancerPublicProfileView } from '@/apps/web/marketplace/FreelancerPublicProfileView';
import { JsonLd, freelancerMetadata, freelancerJsonLd } from '@/lib/seo-detail';
import { seoLocale } from '@/lib/seo';

type Props = { params: Promise<{ username: string }>; searchParams: Promise<{ locale?: string }> };

export async function generateMetadata({ params, searchParams }: Props): Promise<Metadata> {
  const [{ username }, q] = await Promise.all([params, searchParams]);
  return freelancerMetadata(username, seoLocale(q.locale));
}

export default async function Page({ params, searchParams }: Props) {
  const [{ username }, q] = await Promise.all([params, searchParams]);
  const ld = await freelancerJsonLd(username, seoLocale(q.locale));
  return (
    <>
      {ld && <JsonLd data={ld} />}
      <FreelancerPublicProfileView username={username} />
    </>
  );
}
