import type { Metadata } from 'next';
import { FreelancerCatalogView } from '@/apps/web/marketplace/FreelancerCatalogView';

export const metadata: Metadata = { robots: { index: false, follow: true } };

export default function DataAnnotatorsPage() {
  return <FreelancerCatalogView initialRoleFilter="Data Annotator" />;
}
