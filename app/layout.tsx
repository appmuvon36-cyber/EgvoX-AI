import { headers } from 'next/headers';
import { SITE_NAME, SITE_URL, jsonLd } from '@/lib/seo';
import type { Metadata, Viewport } from 'next';
import './globals.css';
import { AppStateProvider } from '@/lib/hooks/useAppState';
import { SiteHeader } from '@/apps/web/shared/SiteHeader';
import { SiteFooter } from '@/apps/web/shared/SiteFooter';
import { MobileBottomNav } from '@/apps/web/shared/MobileBottomNav';
import { GlobalActionModals } from '@/apps/web/shared/GlobalActionModals';
import { OfflineIndicator } from '@/packages/design-system';

export const viewport: Viewport = {
  themeColor: '#027F86',
  width: 'device-width',
  initialScale: 1,
};

export const metadata: Metadata = {
  metadataBase: new URL(process.env.NEXT_PUBLIC_SITE_URL || 'https://egvox.com'),
  // No site-wide canonical: each indexable page declares its own (lib/seo.ts). Pages that do not opt in stay noindex,
  // so private or utility routes never inherit the home page canonical.
  robots: { index: false, follow: true },
  applicationName: SITE_NAME,
  title: { default: 'EgvoX — The Human Experience Data Network & Marketplace', template: '%s' },
  description:
    'Marketplace and managed data operations platform connecting egocentric video contributors, data annotators, dataset vendors, and enterprise teams.',
  appleWebApp: {
    capable: true,
    statusBarStyle: 'default',
    title: 'EgvoX',
  },
  icons: {
    icon: '/icon.svg',
    apple: '/apple-touch-icon.png',
  },
  openGraph: {
    siteName: SITE_NAME,
    title: 'EgvoX — The Human Experience Data Network & Marketplace',
    description:
      'Marketplace and managed data operations platform for egocentric video capture, annotation, QA, and enterprise datasets.',
    type: 'website',
  },
  twitter: {
    card: 'summary_large_image',
    title: 'EgvoX — The Human Experience Data Network & Marketplace',
    description:
      'Marketplace and managed data operations platform for egocentric video capture, annotation, QA, and enterprise datasets.',
  },
};

const DEV_SW_PURGE_SCRIPT = `
(function(){
  try {
    var h = location.hostname || '';
    if (h === 'localhost' || h === '127.0.0.1' || h.indexOf('ais-dev-') === 0) {
      var hadController = !!navigator.serviceWorker && !!navigator.serviceWorker.controller;
      if ('caches' in window) {
        caches.keys().then(function(keys){ keys.forEach(function(k){ caches.delete(k); }); });
      }
      if ('serviceWorker' in navigator) {
        navigator.serviceWorker.getRegistrations().then(function(regs){
          if (regs.length > 0) {
            Promise.all(regs.map(function(r){ return r.unregister(); })).then(function(){
              if (hadController && !sessionStorage.getItem('egvox_sw_purged')) {
                sessionStorage.setItem('egvox_sw_purged', '1');
                location.reload();
              }
            });
          }
        });
      }
    }
  } catch (e) {}
})();
`;

const SITE_JSON_LD = jsonLd({
  '@context': 'https://schema.org',
  '@graph': [
    {
      '@type': 'Organization', '@id': SITE_URL + '/#organization', name: SITE_NAME, url: SITE_URL,
      logo: { '@type': 'ImageObject', url: SITE_URL + '/pwa-512x512.png', width: 512, height: 512 },
      description: 'Egocentric (first-person) video collection, freelancer recruitment, data annotation, QA and managed dataset operations platform.',
      knowsAbout: ['egocentric video', 'first-person video datasets', 'data annotation', 'video annotation', 'quality assurance', 'dataset operations'],
    },
    {
      '@type': 'WebSite', '@id': SITE_URL + '/#website', url: SITE_URL, name: SITE_NAME, inLanguage: ['en', 'id'],
      publisher: { '@id': SITE_URL + '/#organization' },
      potentialAction: {
        '@type': 'SearchAction',
        target: { '@type': 'EntryPoint', urlTemplate: SITE_URL + '/marketplace/services?q={search_term_string}' },
        'query-input': 'required name=search_term_string',
      },
    },
  ],
});

export default async function RootLayout({ children }: { children: React.ReactNode }) {
  const lang = (await headers()).get('x-egvox-locale') === 'id' ? 'id' : 'en';
  return (
    <html
      lang={lang}
      suppressHydrationWarning
    >
      <head>
        <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: SITE_JSON_LD }} />
        <script dangerouslySetInnerHTML={{ __html: DEV_SW_PURGE_SCRIPT }} />
      </head>
      <body
        suppressHydrationWarning
        className="min-h-screen flex flex-col bg-[var(--egvox-bg-canvas)] text-[var(--egvox-text-primary)] antialiased"
      >
        <AppStateProvider initialLocale={lang}>
          <SiteHeader />
          <main className="flex-1">{children}</main>
          <SiteFooter />
          <MobileBottomNav />
          <GlobalActionModals />
          <OfflineIndicator />
        </AppStateProvider>
      </body>
    </html>
  );
}
