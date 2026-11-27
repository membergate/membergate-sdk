/** The Membergate API client.  See client.js. */
import { MembergateArgumentError } from './signing.js';
import type { Components, MethodKey } from './generated.js';

export { MembergateArgumentError };

export declare const VERSION: string;

/** The API could not be reached, or answered with something that is not the API's JSON. */
export declare class MembergateError extends Error {
  constructor(message: string, httpStatus?: number | null, body?: string | null, options?: { cause?: unknown });
  name: 'MembergateError';
  /** The HTTP status, when there was an answer. */
  httpStatus: number | null;
  /** The answer's text, when there was one. */
  body: string | null;
}

/** One answer from the API.  A refusal (wrong password, unknown member) is a response with ok false. */
export declare class MembergateResponse<T = any> {
  constructor(fields: {
    ok: boolean; status: number; subcode: number | null; message: string; data: T; httpStatus: number; raw: Record<string, unknown>;
  });
  /** True when the API did what was asked. */
  ok: boolean;
  /** The API's status code (its statuscode, or the HTTP status). */
  status: number;
  /** The API's subcode, when it gives one (401/101: wrong user ID or password; 401/3: bad signature). */
  subcode: number | null;
  /** The API's message. */
  message: string;
  /** The API's data, decoded from JSON; null when there is none. */
  data: T;
  /** The HTTP status of the answer. */
  httpStatus: number;
  /** The whole answer as sent (not enumerable). */
  raw: Record<string, unknown>;
}

/** AbortSignal where the environment declares one (lib.dom or @types/node). */
type AbortSignalLike = typeof globalThis extends { AbortSignal: { prototype: infer S } } ? S : unknown;

/** Any fetch-compatible function (globalThis.fetch, undici's fetch, a test stub). */
export type FetchLike = (input: string, init: {
  method: string;
  headers: Record<string, string>;
  body?: string;
  signal?: AbortSignalLike;
}) => Promise<{ status: number; text(): Promise<string> }>;

export interface MembergateOptions {
  /** The site's address, https only: https://www.example.com */
  siteUrl: string;
  /** The API key's public key. */
  publicKey: string;
  /** The API key's secret key.  Server side only - never put it in a web page. */
  secretKey: string;
  /** Milliseconds to wait for an answer (default 30000; 0 for no limit). */
  timeout?: number;
  /** Add a random mgnonce value to every call (default true) so identical calls in the same second get distinct signatures. */
  nonce?: boolean;
  /** The fetch to use (default globalThis.fetch). */
  fetch?: FetchLike;
}

export interface RequestOptions {
  /** The timestamp to sign with (UTC, YYYY-MM-DDTHH:MM:SS); default now. */
  timestamp?: string;
  /** The mgnonce value to send; default a random one (when the client's nonce option is on). */
  nonce?: string;
}

export type HttpMethodName = 'GET' | 'POST' | 'PATCH' | 'get' | 'post' | 'patch';

/** A client for one Membergate site's API.  The components are properties: mg.member, mg.cfmbb, ... */
export declare class Membergate {
  constructor(options: MembergateOptions);
  readonly siteUrl: string;
  readonly endpoint: string;
  readonly publicKey: string;
  timeout: number;
  nonce: boolean;
  /** One signed call; values are converted to strings as the API expects. */
  request(httpMethod: HttpMethodName, component: string, apiMethod: string,
    query?: Record<string, unknown> | null, body?: Record<string, unknown> | null,
    options?: RequestOptions): Promise<MembergateResponse>;
  /** Calls one API method by its spec name, checking the arguments first. */
  call(key: MethodKey, args?: Record<string, unknown>): Promise<MembergateResponse>;
}
export interface Membergate extends Components {}

/** An HTTP status and body text -> MembergateResponse (throws MembergateError if it is not the API's). */
export declare function parseResponse(httpStatus: number, text: string): MembergateResponse;

/** A PKCE pair for hosted sign-in (RFC 7636, S256). */
export interface PkcePair {
  /** Keep this; send it to member.exchangeSignInCode as code_verifier. */
  codeVerifier: string;
  /** Put this in the sign-in address. */
  codeChallenge: string;
}
export declare function pkcePair(): Promise<PkcePair>;

export interface SignInUrlOptions {
  siteUrl: string;
  /** The app's ID from the site's API settings. */
  appId: string;
  /** Where the member comes back to with ?code=...&state=... */
  returnUrl: string;
  /** A random value you check when the member comes back. */
  state: string;
  /** From pkcePair(); recommended. */
  codeChallenge?: string;
}
/** Where to send a member for hosted sign-in; exchange the code with member.exchangeSignInCode. */
export declare function signInUrl(options: SignInUrlOptions): string;
