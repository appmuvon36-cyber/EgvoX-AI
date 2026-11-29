import type { PublicContentDTO, PublicContentListDTO, PublicContentType } from '@/packages/api-contracts';

const API_BASE = process.env.EGVOX_API_URL?.replace(/\/$/, '');

export async function fetchPublishedContent(
  contentType: PublicContentType,
  slug: string,
  locale: 'id' | 'en' = 'id'
): Promise<PublicContentDTO | null> {
  if (!API_BASE) return null;
  try {
    const response = await fetch(
      API_BASE + '/api/v1/content/' + encodeURIComponent(contentType) + '/' +
      encodeURIComponent(slug) + '?locale=' + locale,
      { next: { revalidate: 300 } }
    );
    if (!response.ok) return null;
    return await response.json() as PublicContentDTO;
  } catch {
    return null;
  }
}

export async function fetchPublishedContentList(
  contentType: PublicContentType,
  locale: 'id' | 'en' = 'id'
): Promise<PublicContentDTO[]> {
  if (!API_BASE) return [];
  const pageSize = 100;
  const allItems: PublicContentDTO[] = [];
  try {
    for (let offset = 0; ; offset += pageSize) {
      const response = await fetch(
        API_BASE + '/api/v1/content?content_type=' + encodeURIComponent(contentType) +
        '&locale=' + locale + '&limit=' + pageSize + '&offset=' + offset,
        { next: { revalidate: 300 } }
      );
      if (!response.ok) return [];
      const result = await response.json() as PublicContentListDTO;
      allItems.push(...result.items);
      if (result.items.length < pageSize) break;
    }
    return allItems;
  } catch {
    return [];
  }
}
