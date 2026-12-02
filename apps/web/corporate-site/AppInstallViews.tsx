'use client';
// Landing page app distribution: the Web PWA install button (hero) and the Android / iOS store download badges (closing section).
// Store links come from public configuration (NEXT_PUBLIC_ANDROID_STORE_URL / NEXT_PUBLIC_IOS_STORE_URL). Until an app is published,
// its badge says "Coming soon" and is not a link, so the page never points to a store listing that does not exist.
import React, { useState } from 'react';
import { Download, Smartphone, X } from 'lucide-react';
import { usePWAInstall } from '@/lib/hooks/usePWAInstall';

const ANDROID_URL = process.env.NEXT_PUBLIC_ANDROID_STORE_URL || '';
const IOS_URL = process.env.NEXT_PUBLIC_IOS_STORE_URL || '';
const safeStoreUrl = (url: string, host: string) => { try { const u = new URL(url); return u.protocol === 'https:' && u.hostname === host ? u.toString() : ''; } catch { return ''; } };

/** Hero button: native install prompt where supported; install instructions otherwise; hidden once installed. */
export const InstallPwaButton: React.FC<{ locale: string }> = ({ locale }) => {
  const id = locale === 'id';
  const { isInstallable, isInstalled, isIOS, install } = usePWAInstall();
  const [help, setHelp] = useState(false);
  if (isInstalled) return null;
  const onClick = async () => { if (isInstallable) { await install(); return; } setHelp(true); };
  return <div className="relative">
    <button type="button" onClick={() => void onClick()}
      className="inline-flex h-12 items-center gap-2 rounded-xl border border-[#027F86] bg-[var(--egvox-bg-surface)] px-5 text-sm font-semibold text-[#027F86] hover:bg-[#027F86]/5 dark:border-[#04B8B4] dark:text-[#04B8B4] transition-colors">
      <Download className="h-4 w-4" aria-hidden="true" /><span>Install App EgvoX</span>
    </button>
    {help ? <div role="dialog" aria-label={id ? 'Cara memasang aplikasi' : 'How to install the app'}
      className="absolute left-0 top-14 z-30 w-[min(20rem,calc(100vw-2rem))] rounded-xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-4 text-sm shadow-lg">
      <div className="flex items-start justify-between gap-2"><p className="font-semibold text-[var(--egvox-text-primary)]">{id ? 'Pasang EgvoX di perangkat Anda' : 'Install EgvoX on your device'}</p>
        <button type="button" aria-label={id ? 'Tutup' : 'Close'} onClick={() => setHelp(false)} className="text-[var(--egvox-text-muted)]"><X className="h-4 w-4" /></button></div>
      <p className="mt-2 text-[var(--egvox-text-secondary)]">{isIOS
        ? (id ? 'Di Safari, ketuk tombol Bagikan lalu pilih "Tambahkan ke Layar Utama".' : 'In Safari, tap the Share button, then choose "Add to Home Screen".')
        : (id ? 'Buka menu browser (⋮) lalu pilih "Instal aplikasi" atau "Tambahkan ke layar utama". Gunakan Chrome, Edge, atau Samsung Internet.' : 'Open the browser menu (⋮) and choose "Install app" or "Add to Home screen". Use Chrome, Edge or Samsung Internet.')}</p>
    </div> : null}
  </div>;
};

const GooglePlayIcon = () => <svg viewBox="0 0 24 24" className="h-7 w-7" aria-hidden="true">
  <path fill="#34A853" d="M3.6 2.3c-.3.3-.5.8-.5 1.4v16.6c0 .6.2 1.1.5 1.4l.1.1 9.3-9.3v-.2L3.7 2.2z" />
  <path fill="#FBBC04" d="m16.1 15.6-3.1-3.1v-.2l3.1-3.1.1.1 3.7 2.1c1 .6 1 1.6 0 2.2l-3.7 2.1z" />
  <path fill="#EA4335" d="M16.2 15.5 13 12.4l-9.4 9.3c.4.4 1 .4 1.6.1l11-6.3" />
  <path fill="#4285F4" d="M16.2 9.3 5.2 3c-.7-.4-1.3-.3-1.6.1l9.4 9.3z" />
</svg>;
const AppleIcon = () => <svg viewBox="0 0 24 24" className="h-7 w-7 fill-current" aria-hidden="true">
  <path d="M16.4 12.6c0-2.6 2.1-3.8 2.2-3.9-1.2-1.8-3.1-2-3.7-2-1.6-.2-3.1.9-3.9.9-.8 0-2-.9-3.4-.9-1.7 0-3.3 1-4.2 2.6-1.8 3.1-.5 7.7 1.3 10.2.9 1.2 1.9 2.6 3.2 2.6 1.3-.1 1.8-.8 3.3-.8s2 .8 3.4.8c1.4 0 2.3-1.2 3.1-2.5 1-1.4 1.4-2.8 1.4-2.9-.1 0-2.7-1-2.7-4.1zM13.9 5c.7-.9 1.2-2 1.1-3.2-1 0-2.3.7-3 1.6-.7.8-1.3 2-1.1 3.1 1.1.1 2.3-.6 3-1.5z" />
</svg>;

const StoreBadge: React.FC<{ href: string; icon: React.ReactNode; small: string; big: string; soon: string }> = ({ href, icon, small, big, soon }) => {
  const body = <><span className="text-white">{icon}</span><span className="text-left leading-tight"><span className="block text-[10px] uppercase tracking-wide text-white/80">{href ? small : soon}</span>
    <span className="block text-lg font-semibold text-white">{big}</span></span></>;
  const cls = 'inline-flex h-14 min-w-[11.5rem] items-center gap-3 rounded-xl border border-black bg-black px-4';
  return href
    ? <a href={href} target="_blank" rel="noopener noreferrer" className={cls + ' hover:bg-neutral-800 transition-colors'}>{body}</a>
    : <span aria-disabled="true" className={cls + ' cursor-not-allowed opacity-70'}>{body}</span>;
};

/** Closing section: download EgvoX for Android and iOS, plus the Web PWA. */
export const AppDownloadSection: React.FC<{ locale: string }> = ({ locale }) => {
  const id = locale === 'id';
  const android = safeStoreUrl(ANDROID_URL, 'play.google.com');
  const ios = safeStoreUrl(IOS_URL, 'apps.apple.com');
  return <section aria-labelledby="egvox-apps" className="border-t border-[var(--egvox-border-default)] bg-[var(--egvox-bg-canvas)] py-14">
    <div className="mx-auto flex max-w-7xl flex-col items-start gap-8 px-4 sm:px-6 lg:flex-row lg:items-center lg:justify-between lg:px-8">
      <div className="max-w-xl">
        <p className="inline-flex items-center gap-2 text-sm font-semibold text-[#027F86] dark:text-[#04B8B4]"><Smartphone className="h-4 w-4" aria-hidden="true" />{id ? 'Aplikasi EgvoX' : 'EgvoX Apps'}</p>
        <h2 id="egvox-apps" className="mt-2 text-2xl font-bold text-[var(--egvox-text-primary)]">{id ? 'Kelola pekerjaan data Anda dari mana saja' : 'Manage your data work from anywhere'}</h2>
        <p className="mt-3 text-sm leading-relaxed text-[var(--egvox-text-secondary)]">{id
          ? 'Contributor, Data Annotator, dan QA Specialist dapat memantau penawaran, Work Order, milestone, dan notifikasi; vendor dan enterprise dapat mengikuti progres proyek. Gunakan aplikasi Android dan iOS, atau pasang EgvoX langsung dari browser sebagai aplikasi web.'
          : 'Contributors, Data Annotators and QA Specialists track offers, Work Orders, milestones and notifications; vendors and enterprises follow project progress. Use the Android and iOS apps, or install EgvoX straight from your browser as a web app.'}</p>
      </div>
      <div className="flex flex-col gap-3">
        <div className="flex flex-wrap gap-3">
          <StoreBadge href={android} icon={<GooglePlayIcon />} small={id ? 'Dapatkan di' : 'Get it on'} big="Google Play" soon={id ? 'Segera hadir di' : 'Coming soon to'} />
          <StoreBadge href={ios} icon={<AppleIcon />} small={id ? 'Unduh di' : 'Download on the'} big="App Store" soon={id ? 'Segera hadir di' : 'Coming soon to'} />
        </div>
        <InstallPwaButton locale={locale} />
      </div>
    </div>
  </section>;
};
