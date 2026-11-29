import type { MetadataRoute } from 'next';

export default function robots(): MetadataRoute.Robots {
  const base = process.env.NEXT_PUBLIC_SITE_URL || 'https://egvox.ai';
  return {
    rules: {
      userAgent: '*',
      allow: '/',
      disallow: [
        '/admin/',
        '/ops/',
        '/workspace/',
        '/account/',
        '/api/',
        '/login',
        '/register',
        '/enterprise/dashboard/',
        '/vendor/dashboard/',
        '/freelancer/dashboard/',
      ],
    },
    sitemap: base.replace(/\/$/, '') + '/sitemap.xml',
    host: base,
  };
}
