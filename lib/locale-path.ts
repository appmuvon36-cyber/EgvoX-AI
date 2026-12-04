// URL scheme (ADR-0003): English at the root, Bahasa Indonesia under /id.
export type SiteLocale = 'en' | 'id';

export function localePath(path: string, locale: SiteLocale | string): string {
  const clean = path.startsWith('/') ? path : '/' + path;
  if (locale !== 'id') return clean;
  return clean === '/' ? '/id' : '/id' + clean;
}
