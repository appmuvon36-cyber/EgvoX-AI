import type { MetadataRoute } from 'next';

export default function robots(): MetadataRoute.Robots {
  const base = process.env.NEXT_PUBLIC_SITE_URL || 'https://egvox.com';
  return {
    rules: {
      userAgent: '*',
      allow: '/',
      disallow: [
        '/admin',
        '/admin/',
        '/ops',
        '/ops/',
        '/workspace',
        '/workspace/',
        '/account',
        '/account/',
        '/checkout',
        '/checkout/',
        '/api',
        '/api/',
        '/login',
        '/register',
        '/enterprise/dashboard',
        '/enterprise/dashboard/',
        '/vendor/dashboard',
        '/vendor/dashboard/',
        '/freelancer/dashboard',
        '/freelancer/dashboard/',
        '/onboarding',
        '/onboarding/',
      ],
    },
    sitemap: base.replace(/\/$/, '') + '/sitemap.xml',
    host: base,
  };
}
