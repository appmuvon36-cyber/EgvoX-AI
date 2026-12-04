import { RegisterView } from '@/apps/web/marketplace/AuthViews';

export default async function RegisterPage({
  searchParams,
}: {
  searchParams: Promise<{ type?: string; ref?: string }>;
}) {
  const sp = await searchParams;
  return <RegisterView initialType={sp.type} referralCode={sp.ref} />;
}
