import type { Metadata } from 'next';
import { VendorBillingView } from '@/apps/web/workspace/PaymentsViews';

export const metadata: Metadata = { title: 'Recruitment Balance & Billing | EgvoX', robots: { index: false, follow: false } };

export default function BillingPage() {
  return <VendorBillingView />;
}
