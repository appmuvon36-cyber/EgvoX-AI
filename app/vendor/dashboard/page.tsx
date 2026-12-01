import Link from 'next/link';
import { WorkspaceShell } from '@/apps/web/workspace/WorkspaceShell';

export default async function VendorDashboardPage({
  searchParams,
}: {
  searchParams: Promise<{ tab?: string; locale?: string }>;
}) {
  const sp = await searchParams;
  return (
    <><div className="mx-auto max-w-7xl px-4 pt-4 sm:px-6"><Link href="/vendor/portal" className="inline-flex rounded-lg border border-[var(--egvox-border-default)] px-3 py-2 text-xs font-semibold text-[#027F86]">{sp.locale==='id'?'Portal Proyek Vendor →':'Vendor Project Portal →'}</Link><Link href="/notifications" className="ml-2 inline-flex rounded-lg border border-[var(--egvox-border-default)] px-3 py-2 text-xs font-semibold text-[#027F86]">{sp.locale==='id'?'Notifikasi →':'Notifications →'}</Link></div><WorkspaceShell
      key={`vendor-${sp.tab || 'overview'}`}
      initialTab={sp.tab}
      initialRole="vendor"
    /></>
  );
}
