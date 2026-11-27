/**
 * Request signing for the Membergate API.
 *
 * The server (cfcs/api/apisign.cfc) rebuilds each request in a canonical
 * form and signs it the same way; these functions must match it byte for
 * byte.  SDK/spec/signing-vectors.json holds cases worked out by the server
 * itself, and test/signing.test.js checks every one.
 *
 * The rules, in short (SDK/python/src/membergate_api/signing.py is the
 * reference):
 *
 *   - Every argument travels as a string.  valuesToWire() does the
 *     converting: booleans become "true"/"false", numbers their decimal
 *     form, arrays and objects a compact JSON string; null and undefined
 *     are left out.
 *   - Names must be unique ignoring case and made of letters, digits, "_",
 *     "-" and ".".
 *   - Canonical form: {"name":"value",...} - names sorted by their
 *     lower-case form, values exactly as sent (no escaping), or {} when
 *     there are none.  The query string's values are signed as they appear
 *     in the URL, that is percent-encoded; the body's as they are once the
 *     JSON is read.
 *   - Signing key: HMAC-SHA256 chained over timestamp, HTTP method,
 *     component and API method, starting from "MGAPI" + secret key.  Each
 *     step's key is the previous step's upper-case hex digest, used as text.
 *   - String to sign: HMACSHA256, timestamp, HTTP method, component, API
 *     method, SHA-256 of the canonical query, SHA-256 of the canonical body -
 *     joined with "\n".  Digests are upper-case hex.
 *
 * Hashing uses the Web Crypto API (crypto.subtle), so the digest functions
 * are async.
 */

export const ALGORITHM = 'HMACSHA256';
const NAME = /^[A-Za-z0-9_.-]+$/;
const encoder = new TextEncoder();

/** An argument the SDK cannot send: missing, unnamed, duplicated or of the wrong type. */
export class MembergateArgumentError extends Error {
  constructor(message) {
    super(message);
    this.name = 'MembergateArgumentError';
  }
}

function isPlainObject(value) {
  if (value === null || typeof value !== 'object') return false;
  const proto = Object.getPrototypeOf(value);
  return proto === Object.prototype || proto === null;
}

function bigintReplacer(key, value) {
  if (typeof value === 'bigint') {
    if (typeof JSON.rawJSON === 'function') return JSON.rawJSON(value.toString());
    throw new MembergateArgumentError('A BigInt inside an array or object needs JSON.rawJSON (Node 21+); send it as a string.');
  }
  return value;
}

/** Compact JSON, as Python's json.dumps(separators=(',', ':'), ensure_ascii=False). */
export function compactJson(value) {
  return JSON.stringify(value, bigintReplacer);
}

/** One argument value as the string that is sent (undefined: not sent). */
export function toWire(value) {
  if (value === null || value === undefined) return undefined;
  if (typeof value === 'boolean') return value ? 'true' : 'false';
  if (typeof value === 'number') {
    if (!Number.isFinite(value)) throw new MembergateArgumentError('Cannot send ' + String(value) + ': numbers must be finite.');
    return String(value);
  }
  if (typeof value === 'bigint') return value.toString();
  if (typeof value === 'string') return value;
  if (Array.isArray(value) || isPlainObject(value)) return compactJson(value);
  return String(value);
}

/** {name: value} -> {name: string}, checking the names. */
export function valuesToWire(args) {
  const out = {};
  const seen = new Map();
  for (const [name, value] of Object.entries(args || {})) {
    if (typeof name !== 'string' || !NAME.test(name)) {
      throw new MembergateArgumentError('Argument names may use letters, digits, "_", "-" and "." only: ' + JSON.stringify(name));
    }
    const low = name.toLowerCase();
    if (seen.has(low)) {
      throw new MembergateArgumentError('Arguments ' + JSON.stringify(seen.get(low)) + ' and ' + JSON.stringify(name) + ' differ only in case; the API treats them as one.');
    }
    seen.set(low, name);
    const wire = toWire(value);
    if (wire !== undefined) out[name] = wire;
  }
  return out;
}

/** Names sorted by their lower-case form (ordinal). */
export function sortNames(names) {
  return [...names].sort((a, b) => {
    const x = a.toLowerCase();
    const y = b.toLowerCase();
    return x < y ? -1 : x > y ? 1 : 0;
  });
}

/** The server's canonical form of a set of fields (already strings). */
export function canonical(fields) {
  const names = Object.keys(fields || {});
  if (!names.length) return '{}';
  return '{' + sortNames(names).map((k) => '"' + k + '":"' + fields[k] + '"').join(',') + '}';
}

/** RFC 3986 percent-encoding: A-Z a-z 0-9 - . _ ~ stay, all else is %XX of UTF-8. */
export function encodeComponent(value) {
  return encodeURIComponent(value).replace(/[!'()*]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase());
}

/** [query string, {name: encoded value}] - the second is what is signed. */
export function encodeQuery(fields) {
  const encoded = {};
  for (const [k, v] of Object.entries(fields || {})) encoded[k] = encodeComponent(v);
  const qs = sortNames(Object.keys(encoded)).map((k) => k + '=' + encoded[k]).join('&');
  return [qs, encoded];
}

let cryptoPromise = null;

/** The Web Crypto object: globalThis.crypto, or node:crypto's webcrypto on Node 18. */
export function getCrypto() {
  if (globalThis.crypto && globalThis.crypto.subtle) return Promise.resolve(globalThis.crypto);
  if (!cryptoPromise) {
    const name = 'node:' + 'crypto';
    cryptoPromise = import(/* webpackIgnore: true */ name).then((m) => m.webcrypto);
  }
  return cryptoPromise;
}

function hex(buffer) {
  const bytes = new Uint8Array(buffer);
  let s = '';
  for (let i = 0; i < bytes.length; i++) s += bytes[i].toString(16).padStart(2, '0');
  return s.toUpperCase();
}

/** SHA-256 of the UTF-8 text, upper-case hex. */
export async function sha256Hex(text) {
  const c = await getCrypto();
  return hex(await c.subtle.digest('SHA-256', encoder.encode(text)));
}

/** HMAC-SHA256 of message under key (both UTF-8 text), upper-case hex. */
export async function hmacHex(key, message) {
  const c = await getCrypto();
  const k = await c.subtle.importKey('raw', encoder.encode(key), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return hex(await c.subtle.sign('HMAC', k, encoder.encode(message)));
}

/** UTC, to the second: 2026-11-27T14:05:09 */
export function timestamp(now) {
  return (now || new Date()).toISOString().slice(0, 19);
}

export async function signingKey(secretKey, ts, httpMethod, component, apiMethod) {
  let key = 'MGAPI' + secretKey;
  for (const part of [ts, httpMethod.toUpperCase(), component, apiMethod]) {
    key = await hmacHex(key, part);
  }
  return key;
}

export async function stringToSign(ts, httpMethod, component, apiMethod, canonicalQuery, canonicalBody) {
  return [ALGORITHM, ts, httpMethod.toUpperCase(), component, apiMethod,
    await sha256Hex(canonicalQuery), await sha256Hex(canonicalBody)].join('\n');
}

export async function sign(secretKey, ts, httpMethod, component, apiMethod, canonicalQuery, canonicalBody) {
  const key = await signingKey(secretKey, ts, httpMethod, component, apiMethod);
  return hmacHex(key, await stringToSign(ts, httpMethod, component, apiMethod, canonicalQuery, canonicalBody));
}
