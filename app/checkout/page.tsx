import { redirect } from 'next/navigation';

// Phase 08: recruitment funding moved to the regional billing page (/billing, or /id/billing for Indonesia).
export default async function CheckoutPage({ searchParams }: { searchParams: Promise<{ locale?: string }> }) {
  const { locale } = await searchParams;
  redirect(locale === 'id' ? '/id/billing' : '/billing');
}
