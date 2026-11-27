/**
 * The Membergate API client: signing, sending and reading the answer.
 *
 *   import { Membergate } from '@membergate/api';
 *
 *   const mg = new Membergate({ siteUrl: 'https://www.example.com', publicKey: '...', secretKey: '...' });
 *   const r = await mg.member.validateMemberLogin({ userid: 'jdoe', password: '...' });
 *   if (r.ok) console.log(r.data.member_number);
 *   else console.log(r.status, r.subcode, r.message);
 *
 * Every call resolves to a MembergateResponse.  An answer from the API -
 * including a refusal such as 401 for a wrong password - is a response with
 * ok false; only a failure to reach the API, or an answer that is not the
 * API's, rejects with MembergateError.
 *
 * The secret key signs every call: use this client on a server only, never
 * in a web browser.
 */
import * as signing from './signing.js';
import { MembergateArgumentError, encodeComponent, getCrypto } from './signing.js';
import { METHODS, COMPONENTS } from './generated.js';

export { MembergateArgumentError };

export const VERSION = '1.0.0';
const USER_AGENT = 'membergate-api-javascript/' + VERSION;
const HTTP_METHODS = ['GET', 'POST', 'PATCH'];

/** The API could not be reached, or answered with something that is not the API's JSON. */
export class MembergateError extends Error {
  constructor(message, httpStatus = null, body = null, options = undefined) {
    super(message, options);
    this.name = 'MembergateError';
    this.httpStatus = httpStatus;
    this.body = body;
  }
}

/** One answer from the API. */
export class MembergateResponse {
  constructor({ ok, status, subcode, message, data, httpStatus, raw }) {
    this.ok = ok;
    this.status = status;
    this.subcode = subcode;
    this.message = message;
    this.data = data;
    this.httpStatus = httpStatus;
    Object.defineProperty(this, 'raw', { value: raw, enumerable: false, writable: true });
  }
}

function lowerKeys(d) {
  const out = {};
  if (d && typeof d === 'object' && !Array.isArray(d)) {
    for (const [k, v] of Object.entries(d)) out[String(k).toLowerCase()] = v;
  }
  return out;
}

function intOrNull(v) {
  if (typeof v === 'number') return Number.isFinite(v) ? Math.trunc(v) : null;
  if (typeof v === 'boolean') return v ? 1 : 0;
  if (typeof v === 'string' && /^\s*[-+]?[0-9]+\s*$/.test(v)) return parseInt(v, 10);
  return null;
}

/** An HTTP status and body text -> MembergateResponse (throws MembergateError if it is not the API's). */
export function parseResponse(httpStatus, text) {
  let body = null;
  try {
    body = text ? JSON.parse(text) : null;
  } catch (e) {
    body = null;
  }
  const notApi = () => new MembergateError("The answer was not the API's JSON (HTTP " + httpStatus + ').', httpStatus, text);
  if (!body || typeof body !== 'object' || Array.isArray(body)) throw notApi();
  const low = lowerKeys(body);
  if (!('statuscode' in low) && !('error' in low)) throw notApi();
  let data = low.data;
  if (typeof data === 'string' && (data[0] === '[' || data[0] === '{')) {
    try {
      data = JSON.parse(data);
    } catch (e) {
      /* left as text */
    }
  }
  const status = intOrNull(low.statuscode) || httpStatus;
  let error = low.error;
  if (typeof error === 'string') error = ['true', 'yes', '1'].includes(error.trim().toLowerCase());
  const ok = error !== null && error !== undefined ? !error : status >= 200 && status < 300;
  return new MembergateResponse({
    ok: Boolean(ok),
    status,
    subcode: intOrNull(low.subcode),
    message: String(low.message || ''),
    data: data === undefined ? null : data,
    httpStatus,
    raw: body,
  });
}

function checkType(kind, name, value) {
  if (value === null || value === undefined) return undefined;
  const t = typeof value;
  if (kind === 'integer') {
    if ((t === 'number' && Number.isInteger(value)) || t === 'bigint') return value;
    if (t === 'string' && /^-?[0-9]+$/.test(value.trim())) return value;
  } else if (kind === 'boolean') {
    if (t === 'boolean') return value;
    if (t === 'string' && ['true', 'false', 'yes', 'no', '1', '0'].includes(value.toLowerCase())) return value;
  } else if (kind === 'json') {
    return value;
  } else if (kind === 'string') {
    if (t === 'string' || t === 'number' || t === 'bigint') return value;
  }
  let shown;
  try {
    shown = t === 'bigint' ? value + 'n' : JSON.stringify(value);
  } catch (e) {
    shown = String(value);
  }
  throw new MembergateArgumentError(name + ' should be ' + (kind === 'integer' ? 'an ' : 'a ') + kind + ', not ' + shown);
}

function randomHex(c, bytes) {
  const b = c.getRandomValues(new Uint8Array(bytes));
  return Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');
}

let warned = false;
function warnIfBrowser() {
  if (warned) return;
  if (typeof window !== 'undefined' && typeof document !== 'undefined') {
    warned = true;
    // eslint-disable-next-line no-console
    console.warn('@membergate/api: this looks like a web browser. The secret key signs every API call; ' +
      'anyone who can read this page can use it. Call the API from your server instead.');
  }
}

/** A client for one Membergate site's API. */
export class Membergate {
  /**
   * @param {object} options
   * @param {string} options.siteUrl     https://www.example.com
   * @param {string} options.publicKey
   * @param {string} options.secretKey
   * @param {number} [options.timeout]   milliseconds, default 30000
   * @param {boolean} [options.nonce]    add the random mgnonce value (default true)
   * @param {Function} [options.fetch]   a fetch implementation (default globalThis.fetch)
   */
  constructor({ siteUrl, publicKey, secretKey, timeout = 30000, nonce = true, fetch } = {}) {
    if (typeof siteUrl !== 'string' || !siteUrl) throw new TypeError('siteUrl is required.');
    if (typeof publicKey !== 'string' || !publicKey) throw new TypeError('publicKey is required.');
    if (typeof secretKey !== 'string' || !secretKey) throw new TypeError('secretKey is required.');
    siteUrl = siteUrl.replace(/\/+$/, '');
    if (!siteUrl.toLowerCase().startsWith('https://')) throw new TypeError('The API only answers over https.');
    warnIfBrowser();
    this.siteUrl = siteUrl;
    this.endpoint = siteUrl + '/api/request.cfm';
    this.publicKey = publicKey;
    Object.defineProperty(this, '_secretKey', { value: secretKey, enumerable: false });
    this.timeout = timeout;
    this.nonce = nonce;
    const f = fetch || globalThis.fetch;
    if (typeof f !== 'function') throw new TypeError('No fetch is available; pass one as options.fetch.');
    Object.defineProperty(this, '_fetch', { value: fetch ? f : (...a) => globalThis.fetch(...a), enumerable: false });
    for (const [name, Cls] of Object.entries(COMPONENTS)) {
      Object.defineProperty(this, name, { value: new Cls(this), enumerable: true });
    }
  }

  toString() {
    return 'Membergate(' + this.siteUrl + ', publicKey=' + this.publicKey + ')';
  }

  /** Node's util.inspect: never show the secret key. */
  [Symbol.for('nodejs.util.inspect.custom')]() {
    return this.toString();
  }

  /**
   * One signed call.  query and body are {name: value}; values are converted with toWire.
   * options.timestamp and options.nonce override the generated ones (for tests).
   */
  async request(httpMethod, component, apiMethod, query = {}, body = {}, options = {}) {
    httpMethod = String(httpMethod).toUpperCase();
    if (!HTTP_METHODS.includes(httpMethod)) throw new MembergateArgumentError('The API takes GET, POST and PATCH only.');
    const q = signing.valuesToWire(query);
    const b = signing.valuesToWire(body);
    if (httpMethod === 'GET' && Object.keys(b).length) {
      throw new MembergateArgumentError('A GET call has no body; send its arguments in the query.');
    }
    // Every signature is accepted once, and the timestamp is to the second:
    // a random value in the query makes two identical calls in the same
    // second two different requests.  The API ignores it.
    if ([...Object.keys(q), ...Object.keys(b)].some((n) => n.toLowerCase() === 'mgnonce')) {
      throw new MembergateArgumentError('"mgnonce" is the SDK\'s own argument.');
    }
    let nonce = options.nonce;
    if ((nonce === undefined || nonce === null) && this.nonce) nonce = randomHex(await getCrypto(), 8);
    if (nonce) q.mgnonce = String(nonce);
    const [qs, qEncoded] = signing.encodeQuery(q);
    const ts = options.timestamp || signing.timestamp();
    const canonicalQuery = signing.canonical(qEncoded);
    const canonicalBody = signing.canonical(b);
    const sig = await signing.sign(this._secretKey, ts, httpMethod, component, apiMethod, canonicalQuery, canonicalBody);
    const headers = {
      publickey: this.publicKey,
      timestamp: ts,
      component,
      method: apiMethod,
      signature: sig,
      Accept: 'application/json',
      'User-Agent': USER_AGENT,
    };
    const init = { method: httpMethod, headers };
    if (httpMethod !== 'GET') {
      init.body = JSON.stringify(b);
      headers['Content-Type'] = 'application/json; charset=utf-8';
    }
    const url = this.endpoint + (qs ? '?' + qs : '');
    let timer = null;
    if (this.timeout && typeof AbortController === 'function') {
      const controller = new AbortController();
      timer = setTimeout(() => controller.abort(), this.timeout);
      init.signal = controller.signal;
    }
    let status;
    let text;
    try {
      const res = await this._fetch(url, init);
      status = res.status;
      text = await res.text();
    } catch (e) {
      const why = e && e.name === 'AbortError' ? 'timed out after ' + this.timeout + ' ms' : String((e && e.message) || e);
      throw new MembergateError('Could not reach ' + this.endpoint + ': ' + why, null, null, { cause: e });
    } finally {
      if (timer) clearTimeout(timer);
    }
    return parseResponse(status, text);
  }

  /**
   * Calls one API method by its spec name ("member.validateMemberLogin")
   * with one object of arguments, checking them first.  The component
   * objects (mg.member, ...) use this.
   */
  async call(key, args = {}) {
    const entry = METHODS[key];
    if (!entry) throw new MembergateArgumentError('Unknown API method: ' + key);
    const [http, specArgs, oneOf] = entry;
    const dot = key.indexOf('.');
    const component = key.slice(0, dot);
    const method = key.slice(dot + 1);
    if (args === null || args === undefined) args = {};
    if (typeof args !== 'object' || Array.isArray(args)) {
      throw new MembergateArgumentError(key + ' takes one object of arguments.');
    }
    const query = {};
    const body = {};
    const known = new Map(specArgs.map((a) => [a[0].toLowerCase(), a[0]]));
    for (const [name, where, required, kind] of specArgs) {
      const value = checkType(kind, name, args[name]);
      if (value === undefined) {
        if (required) throw new MembergateArgumentError(key + ' needs ' + name);
        continue;
      }
      (where === 'query' ? query : body)[name] = value;
    }
    for (const group of oneOf) {
      const given = group.filter((n) => args[n] !== null && args[n] !== undefined);
      if (given.length !== 1) throw new MembergateArgumentError(key + ' needs exactly one of ' + group.join(', '));
    }
    for (const [name, value] of Object.entries(args)) {
      const low = name.toLowerCase();
      if (known.has(low)) {
        if (known.get(low) !== name) throw new MembergateArgumentError(key + ': ' + name + ' is given twice (the API reads it as ' + known.get(low) + ')');
        continue;
      }
      (http === 'GET' ? query : body)[name] = value;
    }
    return this.request(http, component, method, query, body);
  }
}

function base64Url(bytes) {
  let s = '';
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/** {codeVerifier, codeChallenge} for hosted sign-in (RFC 7636, S256). */
export async function pkcePair() {
  const c = await getCrypto();
  const verifier = base64Url(c.getRandomValues(new Uint8Array(48))).slice(0, 64);
  const digest = await c.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
  return { codeVerifier: verifier, codeChallenge: base64Url(new Uint8Array(digest)) };
}

function formEncode(value) {
  return encodeComponent(String(value)).replace(/%20/g, '+');
}

/**
 * Where to send a member for hosted sign-in; exchange the code with
 * member.exchangeSignInCode.  Takes {siteUrl, appId, returnUrl, state, codeChallenge}.
 */
export function signInUrl({ siteUrl, appId, returnUrl, state, codeChallenge } = {}) {
  for (const [n, v] of [['siteUrl', siteUrl], ['appId', appId], ['returnUrl', returnUrl], ['state', state]]) {
    if (v === undefined || v === null || v === '') throw new MembergateArgumentError('signInUrl needs ' + n);
  }
  const params = [['app', appId], ['return', returnUrl], ['state', state]];
  if (codeChallenge) params.push(['code_challenge', codeChallenge], ['code_challenge_method', 'S256']);
  return String(siteUrl).replace(/\/+$/, '') + '/members/connect.cfm?' + params.map(([k, v]) => k + '=' + formEncode(v)).join('&');
}
