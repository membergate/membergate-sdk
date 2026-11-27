/** Request signing for the Membergate API.  See signing.js for the rules. */

export declare const ALGORITHM: 'HMACSHA256';

/** An argument the SDK cannot send: missing, unnamed, duplicated or of the wrong type. */
export declare class MembergateArgumentError extends Error {
  constructor(message: string);
  name: 'MembergateArgumentError';
}

/** Compact JSON (no spaces), as the server expects for structured arguments. */
export declare function compactJson(value: unknown): string;
/** One argument value as the string that is sent (undefined: not sent). */
export declare function toWire(value: unknown): string | undefined;
/** {name: value} -> {name: string}, checking the names. */
export declare function valuesToWire(args: Record<string, unknown> | null | undefined): Record<string, string>;
/** Names sorted by their lower-case form (ordinal). */
export declare function sortNames(names: Iterable<string>): string[];
/** The server's canonical form of a set of fields (already strings). */
export declare function canonical(fields: Record<string, string> | null | undefined): string;
/** RFC 3986 percent-encoding: A-Z a-z 0-9 - . _ ~ stay, all else is %XX of UTF-8. */
export declare function encodeComponent(value: string): string;
/** [query string, {name: encoded value}] - the second is what is signed. */
export declare function encodeQuery(fields: Record<string, string>): [string, Record<string, string>];
/** The Web Crypto object in use (globalThis.crypto, or node:crypto's webcrypto on Node 18). */
export declare function getCrypto(): Promise<{ readonly subtle: unknown; getRandomValues<T extends ArrayBufferView | null>(array: T): T }>;
/** SHA-256 of the UTF-8 text, upper-case hex. */
export declare function sha256Hex(text: string): Promise<string>;
/** HMAC-SHA256 of message under key (both UTF-8 text), upper-case hex. */
export declare function hmacHex(key: string, message: string): Promise<string>;
/** UTC, to the second: 2026-11-27T14:05:09 */
export declare function timestamp(now?: Date): string;
export declare function signingKey(secretKey: string, ts: string, httpMethod: string, component: string, apiMethod: string): Promise<string>;
export declare function stringToSign(ts: string, httpMethod: string, component: string, apiMethod: string, canonicalQuery: string, canonicalBody: string): Promise<string>;
export declare function sign(secretKey: string, ts: string, httpMethod: string, component: string, apiMethod: string, canonicalQuery: string, canonicalBody: string): Promise<string>;
