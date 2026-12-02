// All 249 ISO 3166-1 alpha-2 country codes (kept identical to backend/shared/countries.py by a test). Display names come
// from standard locale data (Intl.DisplayNames) in English or Bahasa Indonesia, so no hand-written country names are stored.
export const ISO_COUNTRY_CODES = 'AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW'.split(' ');

export interface CountryOption { code: string; name: string }
const cache = new Map<string, CountryOption[]>();

export function countryName(code: string, locale: string): string {
  try {
    const dn = new Intl.DisplayNames([locale === 'id' ? 'id' : 'en'], { type: 'region', fallback: 'code' });
    return dn.of(code) || code;
  } catch { return code; }
}

/** Countries sorted by localized name; Indonesia first for the Indonesian site. */
export function countryOptions(locale: string): CountryOption[] {
  const key = locale === 'id' ? 'id' : 'en';
  const hit = cache.get(key); if (hit) return hit;
  const list = ISO_COUNTRY_CODES.map((code) => ({ code, name: countryName(code, key) }))
    .sort((a, b) => a.name.localeCompare(b.name, key));
  const out = key === 'id' ? [...list.filter((c) => c.code === 'ID'), ...list.filter((c) => c.code !== 'ID')] : list;
  cache.set(key, out);
  return out;
}
