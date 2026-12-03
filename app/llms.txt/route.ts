import { SITE_URL } from '@/lib/seo';
import { fetchTaxonomy } from '@/lib/server-public-api';
import { fetchPublishedContentList } from '@/lib/server-public-content';

// llms.txt (https://llmstxt.org): a plain-language map of public EgvoX pages for AI answer engines (GEO).
// Static product description plus the live approved taxonomy; no counts, prices or unverifiable claims.
// Rendered per request (upstream fetches are cached for 5 minutes): a build-time snapshot would freeze an empty taxonomy.
export const dynamic = 'force-dynamic';

export async function GET() {
  const [taxonomy, faqEn, resourcesEn] = await Promise.all([fetchTaxonomy(), fetchPublishedContentList('faq', 'en'), fetchPublishedContentList('resource', 'en')]);
  const oneLine = (t: string) => t.replace(/\s+/g, ' ').trim();
  // Only published CMS records; sections are omitted entirely when nothing is published.
  const faq = faqEn.filter((f) => f.title && f.body).map((f) => `### ${oneLine(f.title)}\n${oneLine(f.body)}`).join('\n\n');
  const resources = resourcesEn.map((r) => `- [${oneLine(r.title)}](${SITE_URL}/resources/${encodeURIComponent(r.slug)})${r.summary ? ': ' + oneLine(r.summary) : ''}`).join('\n');
  const categories = taxonomy.length
    ? taxonomy.map((d) => `- [${d.label_en} / ${d.label_id}](${SITE_URL}/categories/${d.slug})`).join('\n')
    : '- Category list is temporarily unavailable.';
  const body = `# EgvoX

> EgvoX is an egocentric (first-person) video collection, freelancer recruitment, data annotation, quality assurance (QA) and managed dataset operations platform. It connects video contributors, data annotators, QA specialists, dataset vendors and enterprise teams. Available in English (root URLs) and Bahasa Indonesia (/id URLs).

EgvoX adalah platform pengumpulan video egocentric (sudut pandang pertama), rekrutmen freelancer, anotasi data, quality assurance (QA), dan managed dataset operations. Versi Bahasa Indonesia tersedia di URL berawalan /id.

Key facts:
- Public freelancer listings never show prices or rates; recruiters send private offers ("Recruit Freelancer").
- Raw video is never public inventory; uploads are private, scoped to an authorized Work Order and quarantined for review.
- Uploading does not transfer ownership; consent, ownership and license rights are tracked separately.
- QA is independent and supports partial acceptance.
- Enterprise teams work through managed EgvoX Official Projects; partnership inquiries go through the enterprise form.

## Marketplace
- [Freelancer services catalog](${SITE_URL}/marketplace/services): egocentric video contributors, data annotators and QA specialists; search by country, activity, device, mounting and annotation tool.
- [Vendor project catalog](${SITE_URL}/marketplace/projects): verified vendor data-collection projects; search by country and activity category.
- [Marketplace overview](${SITE_URL}/marketplace)
- [Katalog layanan freelancer (ID)](${SITE_URL}/id/marketplace/services)
- [Katalog project vendor (ID)](${SITE_URL}/id/marketplace/projects)

## Enterprise
- [Enterprise partnership inquiry](${SITE_URL}/enterprise/partnership): managed egocentric dataset collection, annotation and QA.
- [Kemitraan enterprise (ID)](${SITE_URL}/id/enterprise/partnership)

## Activity categories
${categories}

## Resources
- [Resources & help center](${SITE_URL}/resources)
${resources ? resources + '\n' : ''}- [Sitemap](${SITE_URL}/sitemap.xml)
${faq ? '\n## Frequently asked questions\n\n' + faq + '\n' : ''}`;
  return new Response(body, { headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'public, max-age=3600' } });
}
