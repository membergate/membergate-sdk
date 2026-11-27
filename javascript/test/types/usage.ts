// Type-checked (never run) by test/types.test.js when a TypeScript compiler
// is available: how a TypeScript user sees the package.  Every line marked
// as an expected error must be one, or tsc reports it.
import {
  Membergate, MembergateResponse, MembergateError, MembergateArgumentError,
  pkcePair, signInUrl, signing, METHODS, COMPONENTS, VERSION,
} from '@membergate/api';
import type {
  MembergateOptions, MemberValidateMemberLoginArgs, MemberCreateSignInLinkArgs, MethodKey, LmsAnswerQuizArgs,
} from '@membergate/api';
import { sign, canonical } from '@membergate/api/signing';

const options: MembergateOptions = { siteUrl: 'https://www.example.com', publicKey: 'p', secretKey: 's', timeout: 5000, fetch: globalThis.fetch };
const mg = new Membergate(options);

async function main(): Promise<void> {
  const r: MembergateResponse = await mg.member.validateMemberLogin({ userid: 'jdoe', password: 'x', recordLogin: false });
  const ok: boolean = r.ok;
  const status: number = r.status;
  const sub: number | null = r.subcode;
  const msg: string = r.message;
  const http: number = r.httpStatus;
  void [ok, status, sub, msg, http, r.data, r.raw];

  await mg.api.validateAPI();
  await mg.cfmbb.getForums();
  await mg.cfmbb.getThreads({ forumID: 3, page: 1, memberUUID: 'U' });
  await mg.content.getContent({ page: 1, department: 'News', contentType: 'a', searchQuery: '' });
  await mg.lms.answerQuiz({ memberUUID: 'U', courseID: 1, lessonID: 2, quizID: 3, answers: [{ questionId: '1', value: 'a' }], complete: true });
  await mg.bettyai.getLMS({ page: 1 });
  await mg.app.getAppNav({ memberUUID: 'U' });
  await mg.member.updateMemberEmail({ memberuuid: 'U', email: 'a@b.c', someExtra: 1 });
  await mg.member.getMemberByMemberNumber({ member_number: 12345678901234567890n });
  await mg.member.createSignInLink({ member_number: 1 });
  await mg.member.createSignInLink({ memberuuid: 'U', destination: '/members/' });
  await mg.request('GET', 'api', 'validateAPI', {}, null, { timestamp: '2026-11-27T00:00:00', nonce: 'abc' });
  await mg.call('member.passwordReset', { email: 'a@b.c' });

  // @ts-expect-error password is required
  await mg.member.validateMemberLogin({ userid: 'jdoe' });
  // @ts-expect-error page is an integer
  await mg.bettyai.getContent({ page: true });
  // @ts-expect-error member_number or memberuuid, not both
  await mg.member.createSignInLink({ member_number: 1, memberuuid: 'U' });
  // @ts-expect-error member_number or memberuuid is needed
  await mg.member.createSignInLink({ destination: '/x' });
  // @ts-expect-error no such method
  await mg.member.deleteEverything();
  // @ts-expect-error no such component
  void mg.nothing;
  // @ts-expect-error not an API method key
  await mg.call('member.nothing');
  // @ts-expect-error the API takes GET, POST and PATCH only
  await mg.request('DELETE', 'api', 'validateAPI');

  const pair = await pkcePair();
  const url: string = signInUrl({ siteUrl: 'https://www.example.com', appId: 'A', returnUrl: 'myapp://cb', state: 's', codeChallenge: pair.codeChallenge });
  const verifier: string = pair.codeVerifier;
  await mg.member.exchangeSignInCode({ code: 'c', code_verifier: verifier, return_url: 'myapp://cb' });
  void url;

  const sig: Promise<string> = sign('s', 't', 'GET', 'api', 'validateAPI', canonical({}), '{}');
  const wire: Record<string, string> = signing.valuesToWire({ a: 1 });
  void [sig, wire];

  const key: MethodKey = 'lms.getCourse';
  const entry = METHODS[key];
  const httpMethod: 'GET' | 'POST' | 'PATCH' = entry[0];
  void [httpMethod, COMPONENTS.member, VERSION];

  const a: MemberValidateMemberLoginArgs = { userid: 'u', password: 'p' };
  const b: MemberCreateSignInLinkArgs = { memberuuid: 'U' };
  const c: LmsAnswerQuizArgs = { memberUUID: 'U', courseID: '1', lessonID: '1', quizID: '1', answers: [] };
  void [a, b, c];

  try {
    await mg.api.validateAPI();
  } catch (e) {
    if (e instanceof MembergateError) {
      const h: number | null = e.httpStatus;
      const body: string | null = e.body;
      void [h, body];
    } else if (e instanceof MembergateArgumentError) {
      const m: string = e.message;
      void m;
    }
  }
}

void main;
