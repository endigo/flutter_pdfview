export type PdfSource =
  | string
  | Uint8Array
  | {uri: string; headers?: Readonly<Record<string, string>>; cache?: boolean}
  | {asset: string}
  | {base64: string}
  | {bytes: Uint8Array};

const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

function base64(bytes: Uint8Array) {
  const chunks = [];
  let chunk = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const n = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
    chunk += alphabet[n >>> 18] + alphabet[(n >>> 12) & 63] +
      (i + 1 < bytes.length ? alphabet[(n >>> 6) & 63] : '=') +
      (i + 2 < bytes.length ? alphabet[n & 63] : '=');
    if (chunk.length >= 16384) {
      chunks.push(chunk);
      chunk = '';
    }
  }
  return chunks.join('') + chunk;
}

export function encodeSource(source: PdfSource): string {
  if (typeof source === 'string') return JSON.stringify({kind: 'raw', uri: source});
  if ('asset' in source) {
    const path = source.asset.replace(/^\/+/, '').split('/').map(encodeURIComponent).join('/');
    return encodeSource('asset:///' + path);
  }
  if ('uri' in source) {
    if (!/^https?:\/\//i.test(source.uri)) return encodeSource(source.uri);
    const pairs = Object.entries(source.headers ?? {}).map(([key, value]) => [key.toLowerCase(), value]);
    pairs.sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0);
    return JSON.stringify({kind: 'http', uri: source.uri, headers: Object.fromEntries(pairs), cache: !!source.cache});
  }
  const data = 'base64' in source ? source.base64 : base64('bytes' in source ? source.bytes : source);
  return encodeSource('data:application/pdf;base64,' + data);
}
