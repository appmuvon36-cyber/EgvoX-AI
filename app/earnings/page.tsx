import type { Metadata } from 'next';
import { FreelancerEarningsView } from '@/apps/web/workspace/PaymentsViews';

export const metadata: Metadata = { title: 'Earnings & Payouts | EgvoX', robots: { index: false, follow: false } };

export default function EarningsPage() {
  return <FreelancerEarningsView />;
}
