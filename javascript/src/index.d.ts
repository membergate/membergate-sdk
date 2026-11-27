/** Membergate API client for JavaScript and TypeScript.  See README.md. */
import * as signing from './signing.js';

export {
  Membergate, MembergateResponse, MembergateError, MembergateArgumentError,
  parseResponse, pkcePair, signInUrl, VERSION,
} from './client.js';
export type {
  MembergateOptions, RequestOptions, FetchLike, HttpMethodName, PkcePair, SignInUrlOptions,
} from './client.js';
export * from './generated.js';
export { signing };
