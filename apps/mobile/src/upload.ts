// Phase 18 native upload: incremental SHA-256 and resumable TUS 1.0 upload of a picked video against the same FastAPI
// upload-session contract as the Web PWA (endpoint, one-object signature token, object name). The file is read in chunks
// from disk, so multi-GB videos are never held in memory; no storage credential exists in the app.
import * as SecureStore from 'expo-secure-store';
import { File } from 'expo-file-system';

const K = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

export class Sha256 {
  private h = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  private w = new Uint32Array(64);
  private buffer = new Uint8Array(64);
  private buffered = 0;
  private length = 0; // bytes; safe up to 2^53

  private block(data: Uint8Array, offset: number) {
    const w = this.w; const h = this.h;
    for (let i = 0; i < 16; i++) w[i] = (data[offset + i * 4] << 24) | (data[offset + i * 4 + 1] << 16) | (data[offset + i * 4 + 2] << 8) | data[offset + i * 4 + 3];
    for (let i = 16; i < 64; i++) {
      const a = w[i - 15], b = w[i - 2];
      const s0 = ((a >>> 7) | (a << 25)) ^ ((a >>> 18) | (a << 14)) ^ (a >>> 3);
      const s1 = ((b >>> 17) | (b << 15)) ^ ((b >>> 19) | (b << 13)) ^ (b >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) | 0;
    }
    let a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (let i = 0; i < 64; i++) {
      const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
      const t1 = (hh + S1 + ((e & f) ^ (~e & g)) + K[i] + w[i]) | 0;
      const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
      const t2 = (S0 + ((a & b) ^ (a & c) ^ (b & c))) | 0;
      hh = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
    }
    h[0] = (h[0] + a) | 0; h[1] = (h[1] + b) | 0; h[2] = (h[2] + c) | 0; h[3] = (h[3] + d) | 0;
    h[4] = (h[4] + e) | 0; h[5] = (h[5] + f) | 0; h[6] = (h[6] + g) | 0; h[7] = (h[7] + hh) | 0;
  }

  update(data: Uint8Array): this {
    this.length += data.length;
    let i = 0;
    if (this.buffered) {
      while (this.buffered < 64 && i < data.length) this.buffer[this.buffered++] = data[i++];
      if (this.buffered === 64) { this.block(this.buffer, 0); this.buffered = 0; }
    }
    for (; i + 64 <= data.length; i += 64) this.block(data, i);
    while (i < data.length) this.buffer[this.buffered++] = data[i++];
    return this;
  }

  hex(): string {
    const bits = this.length * 8;
    const pad = new Uint8Array(((this.buffered < 56 ? 56 : 120) - this.buffered) + 8);
    pad[0] = 0x80;
    const hi = Math.floor(bits / 0x100000000), lo = bits >>> 0;
    const n = pad.length;
    pad[n - 8] = hi >>> 24; pad[n - 7] = hi >>> 16; pad[n - 6] = hi >>> 8; pad[n - 5] = hi;
    pad[n - 4] = lo >>> 24; pad[n - 3] = lo >>> 16; pad[n - 2] = lo >>> 8; pad[n - 1] = lo;
    this.length -= pad.length; // padding is not message data
    this.update(pad);
    return Array.from(this.h, (x) => (x >>> 0).toString(16).padStart(8, '0')).join('');
  }
}

export type UploadContract = { protocol: 'tus'; endpoint: string; headers: Record<string, string>; chunk_size: number;
  metadata: { bucketName: string; objectName: string; contentType: string } };

const HASH_CHUNK = 4 * 1024 * 1024;
const b64 = (s: string) => { const bytes = new TextEncoder().encode(s); let bin = ''; bytes.forEach((b) => { bin += String.fromCharCode(b); }); return globalThis.btoa(bin); };
const resumeKey = (sessionId: string) => 'egvox_tus_' + sessionId.replace(/[^a-zA-Z0-9]/g, '');

/** SHA-256 of a local file, read in chunks from disk. */
export async function sha256Uri(uri: string, onProgress?: (done: number, total: number) => void, isCancelled?: () => boolean): Promise<{ sha256: string; size: number }> {
  const handle = new File(uri).open();
  try {
    const size = handle.size ?? 0;
    const hash = new Sha256();
    let done = 0;
    while (done < size) {
      if (isCancelled?.()) throw new Error('canceled');
      const chunk = await handle.readBytes(HASH_CHUNK);
      if (!chunk.length) break;
      hash.update(chunk); done += chunk.length; onProgress?.(done, size);
    }
    return { sha256: hash.hex(), size };
  } finally { handle.close(); }
}

function send(method: string, url: string, headers: Record<string, string>, body?: ArrayBuffer): Promise<{ status: number; header: (n: string) => string | null }> {
  return new Promise((resolve, reject) => {
    const xhr = new XMLHttpRequest();
    xhr.open(method, url);
    Object.entries(headers).forEach(([k, v]) => xhr.setRequestHeader(k, v));
    xhr.onload = () => resolve({ status: xhr.status, header: (n) => xhr.getResponseHeader(n) });
    xhr.onerror = () => reject(new Error('network'));
    xhr.ontimeout = () => reject(new Error('timeout'));
    xhr.timeout = 120000;
    xhr.send(body ?? null);
  });
}

/** Resumable TUS upload; the upload URL is kept in the secure store per session so an interrupted upload resumes. */
export async function tusUploadUri(uri: string, size: number, sessionId: string, contract: UploadContract, onProgress: (sent: number) => void,
                                   isCancelled?: () => boolean): Promise<void> {
  const base = { 'Tus-Resumable': '1.0.0', ...contract.headers };
  let location = await SecureStore.getItemAsync(resumeKey(sessionId));
  let offset = 0;
  if (location) {
    const head = await send('HEAD', location, base).catch(() => null);
    if (head && head.status >= 200 && head.status < 300 && head.header('Upload-Offset')) offset = Number(head.header('Upload-Offset'));
    else location = null;
  }
  if (!location) {
    const meta = Object.entries({ ...contract.metadata, cacheControl: 'private, max-age=0' }).map(([k, v]) => `${k} ${b64(v)}`).join(',');
    const created = await send('POST', contract.endpoint, { ...base, 'Upload-Length': String(size), 'Upload-Metadata': meta });
    if (created.status !== 201) throw new Error(created.status === 409 ? 'already_uploaded' : `start_failed_${created.status}`);
    const loc = created.header('Location');
    if (!loc) throw new Error('no_location');
    location = new URL(loc, contract.endpoint).toString();
    await SecureStore.setItemAsync(resumeKey(sessionId), location);
  }
  onProgress(offset);
  const handle = new File(uri).open();
  try {
    let attempt = 0;
    while (offset < size) {
      if (isCancelled?.()) throw new Error('canceled');
      handle.offset = offset;
      const chunk = await handle.readBytes(Math.min(contract.chunk_size, size - offset));
      try {
        const res = await send('PATCH', location, { ...base, 'Upload-Offset': String(offset), 'Content-Type': 'application/offset+octet-stream' },
          chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength) as ArrayBuffer);
        if (res.status === 204) { offset = Number(res.header('Upload-Offset') ?? offset + chunk.length); attempt = 0; onProgress(offset); continue; }
        if (res.status === 409 || res.status === 404 || res.status === 410) {
          const head = await send('HEAD', location, base);
          if (head.status < 200 || head.status >= 300) { await SecureStore.deleteItemAsync(resumeKey(sessionId)); throw new Error('expired'); }
          offset = Number(head.header('Upload-Offset') ?? offset); continue;
        }
        throw new Error(`chunk_failed_${res.status}`);
      } catch (error) {
        if (error instanceof Error && (error.message === 'expired' || error.message === 'canceled')) throw error;
        if (++attempt > 5) throw error instanceof Error ? error : new Error('upload_failed');
        await new Promise((r) => setTimeout(r, Math.min(20000, 1000 * 2 ** attempt)));
      }
    }
  } finally { handle.close(); }
  await SecureStore.deleteItemAsync(resumeKey(sessionId));
}
