import type {NextConfig} from 'next';

// Phase 20 security headers for every page and BFF response. Scripts and styles are first-party only ('unsafe-inline' is
// required by the Next.js runtime bootstrap); browsers talk only to this origin plus Supabase Storage (signed media and
// resumable uploads). Cloudflare Web Analytics (injected at the edge, cookieless) may load its beacon. Pages cannot be framed, and device features the web app never uses (camera, microphone,
// geolocation, payment, USB) are disabled.
const isDev = process.env.NODE_ENV !== 'production';
const CSP = [
  "default-src 'self'",
  `script-src 'self' 'unsafe-inline' https://static.cloudflareinsights.com${isDev ? " 'unsafe-eval'" : ''}`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob: https:",
  "media-src 'self' blob: https://*.supabase.co",
  "font-src 'self' data:",
  `connect-src 'self' https://*.supabase.co https://cloudflareinsights.com${isDev ? ' ws: http://localhost:*' : ''}`,
  "worker-src 'self' blob:",
  "manifest-src 'self'",
  "frame-src 'none'",
  "frame-ancestors 'none'",
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'self'",
  ...(isDev ? [] : ['upgrade-insecure-requests']),
].join('; ');
const SECURITY_HEADERS = [
  { key: 'Content-Security-Policy', value: CSP },
  { key: 'Strict-Transport-Security', value: 'max-age=63072000; includeSubDomains; preload' },
  { key: 'X-Frame-Options', value: 'DENY' },
  { key: 'X-Content-Type-Options', value: 'nosniff' },
  { key: 'Referrer-Policy', value: 'strict-origin-when-cross-origin' },
  { key: 'Permissions-Policy', value: 'camera=(), microphone=(), geolocation=(), payment=(), usb=(), interest-cohort=()' },
  { key: 'Cross-Origin-Opener-Policy', value: 'same-origin' },
  { key: 'X-DNS-Prefetch-Control', value: 'off' },
];

const nextConfig: NextConfig = {
  reactStrictMode: true,
  poweredByHeader: false,
  compress: true,
  // Render page metadata (title, description, canonical, hreflang, Open Graph) in the initial <head> for every client
  // instead of streaming it into <body>. Search engines and AI answer engines that are not on Next.js' bot list, and
  // audit tools, otherwise miss the tags.
  htmlLimitedBots: /.*/,
  images: { formats: ['image/avif', 'image/webp'] },
  async headers() {
    // Long-lived caching for static public assets (fingerprinted _next/static is already immutable).
    const assetCache = [{ key: 'Cache-Control', value: 'public, max-age=2592000, stale-while-revalidate=86400' }];
    return [
      { source: '/:path*', headers: SECURITY_HEADERS },
      // API responses may be fetched by rendering crawlers (robots.txt allows the public read endpoints) but are never
      // indexed as pages.
      { source: '/api/:path*', headers: [{ key: 'X-Robots-Tag', value: 'noindex, nofollow' }] },
      { source: '/assets/:path*', headers: assetCache },
      { source: '/images/:path*', headers: assetCache },
      { source: '/:file(icon.svg|apple-touch-icon.png|pwa-192x192.png|pwa-512x512.png|pwa-maskable-512x512.png)', headers: assetCache },
    ];
  },
  eslint: {
    ignoreDuringBuilds: true,
  },
  typescript: {
    ignoreBuildErrors: false,
  },
  output: 'standalone',
  transpilePackages: ['motion'],
  webpack: (config, {dev}) => {
    // HMR is disabled in AI Studio via DISABLE_HMR env var.
    // Do not modify—file watching is disabled to prevent flickering during agent edits.
    if (dev && process.env.DISABLE_HMR === 'true') {
      config.watchOptions = {
        ignored: /.*/,
      };
    }
    return config;
  },
};

export default nextConfig;
