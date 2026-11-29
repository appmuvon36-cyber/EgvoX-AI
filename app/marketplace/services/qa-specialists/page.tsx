import type { Metadata } from 'next';
import { FreelancerCatalogView } from '@/apps/web/marketplace/FreelancerCatalogView';

export const metadata: Metadata = { robots: { index: false, follow: true } };

export default function QaSpecialistsPage() {
  return <FreelancerCatalogView initialRoleFilter="QA Specialist" />;
}
