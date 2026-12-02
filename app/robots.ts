import type { MetadataRoute } from 'next';
import { SITE_URL } from '@/lib/seo';

// Private, transactional and auth routes are excluded for every crawler in both locales (/id mirrors the root).
const PRIVATE = [
  '/admin', '/ops', '/workspace', '/account', '/checkout', '/billing', '/earnings', '/annotation', '/work-orders', '/agreements',
  '/notifications', '/login', '/register', '/forgot-password', '/verify-email', '/accept-invitation', '/onboarding',
  '/enterprise/dashboard', '/vendor', '/freelancer/', '/providers',
];
const disallow = ['/api/', ...PRIVATE.flatMap((p) => [p, '/id' + p])];

// Search and AI answer-engine crawlers may read public catalog and resource pages (GEO); nothing private is exposed.
const AI_AGENTS = ['GPTBot', 'OAI-SearchBot', 'ChatGPT-User', 'ClaudeBot', 'Claude-User', 'Claude-SearchBot', 'PerplexityBot', 'Perplexity-User', 'Google-Extended', 'Applebot-Extended', 'Bingbot', 'CCBot'];

export default function robots(): MetadataRoute.Robots {
  return {
    rules: [
      { userAgent: '*', allow: '/', disallow },
      { userAgent: AI_AGENTS, allow: ['/', '/llms.txt'], disallow },
    ],
    sitemap: SITE_URL + '/sitemap.xml',
    host: SITE_URL,
  };
}
