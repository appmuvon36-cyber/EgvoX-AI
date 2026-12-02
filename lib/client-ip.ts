// Visitor address behind Cloudflare and the Railway edge (mirrors backend/shared/client_ip.py). The right-most
// X-Forwarded-For entry is the peer seen by the Railway edge; when that peer is a Cloudflare edge address the visitor is in
// CF-Connecting-IP. Left-most X-Forwarded-For values and CF-Connecting-IP from other peers are client-controlled.
const V4 = ['173.245.48.0/20', '103.21.244.0/22', '103.22.200.0/22', '103.31.4.0/22', '141.101.64.0/18', '108.162.192.0/18',
  '190.93.240.0/20', '188.114.96.0/20', '197.234.240.0/22', '198.41.128.0/17', '162.158.0.0/15', '104.16.0.0/13', '104.24.0.0/14',
  '172.64.0.0/13', '131.0.72.0/22'];
const V6 = ['2400:cb00::/32', '2606:4700::/32', '2803:f800::/32', '2405:b500::/32', '2405:8100::/32', '2a06:98c0::/29', '2c0f:f248::/32'];

function v4ToInt(ip: string): number | null {
  const m = ip.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (!m) return null;
  const parts = m.slice(1).map(Number);
  if (parts.some((p) => p > 255)) return null;
  return ((parts[0] << 24) >>> 0) + (parts[1] << 16) + (parts[2] << 8) + parts[3];
}
function v6ToBigInt(ip: string): bigint | null {
  if (!/^[0-9a-f:]+$/i.test(ip) || !ip.includes(':')) return null;
  const [head, tail] = ip.split('::');
  const h = head ? head.split(':') : [];
  const t = tail !== undefined ? (tail ? tail.split(':') : []) : [];
  if (tail === undefined && h.length !== 8) return null;
  const groups = tail === undefined ? h : [...h, ...Array(8 - h.length - t.length).fill('0'), ...t];
  if (groups.length !== 8) return null;
  return groups.reduce((acc, g) => (acc << BigInt(16)) + BigInt(parseInt(g || '0', 16)), BigInt(0));
}
export function isCloudflare(address: string): boolean {
  let ip = address.trim().replace(/^\[|\]$/g, '').toLowerCase();
  if (ip.startsWith('::ffff:') && ip.includes('.')) ip = ip.slice(7);
  const v4 = v4ToInt(ip);
  if (v4 !== null) return V4.some((cidr) => { const [base, bits] = cidr.split('/'); const mask = Number(bits) === 0 ? 0 : (~0 << (32 - Number(bits))) >>> 0; return ((v4 & mask) >>> 0) === ((v4ToInt(base)! & mask) >>> 0); });
  const v6 = v6ToBigInt(ip);
  if (v6 === null) return false;
  return V6.some((cidr) => { const [base, bits] = cidr.split('/'); const shift = BigInt(128 - Number(bits)); return (v6 >> shift) === (v6ToBigInt(base)! >> shift); });
}
export function resolveClientAddress(forwardedFor: string | null, cfConnectingIp: string | null, realIp: string | null): string {
  const hops = (forwardedFor || '').split(',').map((x) => x.trim()).filter(Boolean);
  const peer = hops[hops.length - 1] || realIp || '';
  const cf = (cfConnectingIp || '').trim();
  if (peer && cf && isCloudflare(peer) && (v4ToInt(cf) !== null || v6ToBigInt(cf.toLowerCase()) !== null)) return cf;
  return peer;
}
