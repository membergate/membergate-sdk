// The client without a network: arguments, the request it would send, and reading answers.
import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import {
  Membergate, MembergateArgumentError, MembergateError, MembergateResponse,
  parseResponse, pkcePair, signInUrl, signing, METHODS, COMPONENTS,
} from '../src/index.js';

const OK = '{"ERROR":false,"STATUSCODE":200,"MESSAGE":"OK","DATA":{"a":1}}';

function stub(answer = OK, status = 200) {
  const sent = [];
  const fetch = async (url, init) => {
    sent.push({ url, init });
    return { status, text: async () => answer };
  };
  return { sent, fetch };
}

function client(fetch, extra = {}) {
  return new Membergate({ siteUrl: 'https://example.com/', publicKey: 'PUB', secretKey: 'SECRET', fetch, ...extra });
}

describe('construction', () => {
  test('https only', () => {
    assert.throws(() => new Membergate({ siteUrl: 'http://example.com', publicKey: 'P', secretKey: 'S' }), TypeError);
  });
  test('keys are required', () => {
    assert.throws(() => new Membergate({ siteUrl: 'https://example.com', publicKey: 'P' }), TypeError);
  });
  test('the secret key is not shown', () => {
    const mg = client(stub().fetch);
    assert.ok(!JSON.stringify(mg).includes('SECRET'));
    assert.ok(!String(mg).includes('SECRET'));
    assert.equal(mg.endpoint, 'https://example.com/api/request.cfm');
  });
  test('one object per component, one function per method', () => {
    const mg = client(stub().fetch);
    for (const key of Object.keys(METHODS)) {
      const [c, m] = key.split('.');
      assert.equal(typeof mg[c][m], 'function', key);
    }
    assert.deepEqual(Object.keys(COMPONENTS).sort(), ['api', 'app', 'bettyai', 'cfmbb', 'content', 'lms', 'member']);
    assert.equal(Object.keys(METHODS).length, 40);
  });
  test('warns, but works, in a browser', () => {
    globalThis.window = {};
    globalThis.document = {};
    const warn = console.warn;
    const said = [];
    console.warn = (m) => said.push(m);
    try {
      client(stub().fetch);
    } finally {
      console.warn = warn;
      delete globalThis.window;
      delete globalThis.document;
    }
    assert.equal(said.length, 1);
    assert.match(said[0], /secret key/);
  });
});

describe('arguments', () => {
  const s = stub();
  const mg = client(s.fetch);
  test('a missing required argument', async () => {
    await assert.rejects(mg.member.validateMemberLogin({ userid: 'x' }), MembergateArgumentError);
    await assert.rejects(mg.member.validateMemberLogin({ userid: 'x', password: null }), MembergateArgumentError);
    await assert.rejects(mg.member.validateMemberLogin(), MembergateArgumentError);
  });
  test('one of', async () => {
    await assert.rejects(mg.member.createSignInLink({}), /exactly one of member_number, memberuuid/);
    await assert.rejects(mg.member.createSignInLink({ member_number: 1, memberuuid: 'X' }), MembergateArgumentError);
  });
  test('types are checked', async () => {
    await assert.rejects(mg.cfmbb.getThreads({ forumID: '1', page: 'first' }), /page should be an integer/);
    await assert.rejects(mg.cfmbb.getThreads({ forumID: '1', page: 1.5 }), MembergateArgumentError);
    await assert.rejects(mg.cfmbb.getThreads({ forumID: true, page: 1 }), /forumID should be a string/);
    await assert.rejects(mg.member.validateMemberLogin({ userid: 'x', password: 'y', recordLogin: 'maybe' }), MembergateArgumentError);
    await assert.rejects(mg.member.validateMemberLogin({ userid: 'x', password: 'y', recordLogin: 1 }), MembergateArgumentError);
  });
  test('accepted types', async () => {
    const before = s.sent.length;
    await mg.cfmbb.getThreads({ forumID: 1, page: ' 2 ' });
    await mg.cfmbb.getThreads({ forumID: '1', page: 3n });
    await mg.member.validateMemberLogin({ userid: 'x', password: 'y', recordLogin: 'No' });
    assert.equal(s.sent.length, before + 3);
  });
  test('a key given twice ignoring case', async () => {
    await assert.rejects(mg.member.validateMemberLogin({ userid: 'x', password: 'y', UserID: 'z' }), /given twice/);
    await assert.rejects(mg.api.validateAPI({ a: 1, A: 2 }), /differ only in case/);
  });
  test('arguments must be one object', async () => {
    await assert.rejects(mg.api.validateAPI([1]), MembergateArgumentError);
  });
  test('mgnonce is reserved', async () => {
    await assert.rejects(mg.request('GET', 'api', 'validateAPI', { MGNonce: '1' }), /mgnonce/);
  });
  test('GET has no body; only GET, POST and PATCH', async () => {
    await assert.rejects(mg.request('GET', 'api', 'validateAPI', {}, { a: 1 }), MembergateArgumentError);
    await assert.rejects(mg.request('DELETE', 'api', 'validateAPI'), MembergateArgumentError);
  });
});

describe('sending', () => {
  test('a GET', async () => {
    const s = stub();
    const r = await client(s.fetch).cfmbb.getThreads({ forumID: 3, page: 1 });
    const { url, init } = s.sent[0];
    assert.equal(init.method, 'GET');
    assert.match(url, /^https:\/\/example\.com\/api\/request\.cfm\?forumID=3&mgnonce=[0-9a-f]{16}&page=1$/);
    assert.equal(init.body, undefined);
    assert.equal(init.headers['Content-Type'], undefined);
    assert.equal(init.headers.publickey, 'PUB');
    assert.equal(init.headers.component, 'cfmbb');
    assert.equal(init.headers.method, 'getThreads');
    assert.match(init.headers.timestamp, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/);
    assert.match(init.headers.signature, /^[0-9A-F]{64}$/);
    assert.ok(r instanceof MembergateResponse);
    assert.equal(r.ok, true);
    assert.deepEqual(r.data, { a: 1 });
  });

  test('the signature matches signing', async () => {
    const s = stub();
    await client(s.fetch).request('PATCH', 'member', 'updateMemberEmail', { memberuuid: 'U-1' }, { email: 'a@b.c' },
      { timestamp: '2026-11-27T00:00:00', nonce: 'n1' });
    const { url, init } = s.sent[0];
    assert.equal(url, 'https://example.com/api/request.cfm?memberuuid=U-1&mgnonce=n1');
    const cq = signing.canonical({ memberuuid: 'U-1', mgnonce: 'n1' });
    const cb = signing.canonical({ email: 'a@b.c' });
    assert.equal(init.headers.signature, await signing.sign('SECRET', '2026-11-27T00:00:00', 'PATCH', 'member', 'updateMemberEmail', cq, cb));
    assert.equal(init.headers['Content-Type'], 'application/json; charset=utf-8');
    assert.deepEqual(JSON.parse(init.body), { email: 'a@b.c' });
  });

  test('matches a server vector end to end', async () => {
    const s = stub();
    const m = new Membergate({ siteUrl: 'https://example.com', publicKey: 'P', secretKey: '5F1C0FFEE0DDBA11DEADBEEF00C0FFEE11223344', fetch: s.fetch });
    await m.request('POST', 'cfmbb', 'postMessage', {}, {
      memberUUID: 'E0107B75-5056-A81C-E350DAECD40B48B1', forumID: '1', threadID: '2', body: '<p>Hello, <b>world</b> &amp; all</p>',
    }, { timestamp: '2026-11-27T14:05:09', nonce: 'fedcba9876543210' });
    assert.equal(s.sent[0].init.headers.signature, 'FF5E819E93FBC47549BD7925161727FE6BF62A468E8F69E64DD7A6C0ED457A17');
    assert.equal(s.sent[0].url, 'https://example.com/api/request.cfm?mgnonce=fedcba9876543210');
    assert.equal(s.sent[0].init.body, '{"memberUUID":"E0107B75-5056-A81C-E350DAECD40B48B1","forumID":"1","threadID":"2","body":"<p>Hello, <b>world</b> &amp; all</p>"}');
  });

  test('a structured argument goes as JSON text', async () => {
    const s = stub();
    await client(s.fetch).lms.answerQuiz({
      memberUUID: 'M', courseID: 1, lessonID: 2, quizID: 3, answers: [{ questionId: '1', value: 'a' }], complete: true,
    });
    const body = JSON.parse(s.sent[0].init.body);
    assert.equal(body.answers, '[{"questionId":"1","value":"a"}]');
    assert.equal(body.complete, 'true');
    assert.equal(body.courseID, '1');
  });

  test('extra keys pass through: query for GET, body otherwise', async () => {
    const s = stub();
    const mg = client(s.fetch);
    await mg.api.validateAPI({ extra: 'x y' });
    assert.match(s.sent[0].url, /[?&]extra=x%20y(&|$)/);
    await mg.member.passwordReset({ email: 'a@b.c', lang: 'en' });
    assert.deepEqual(JSON.parse(s.sent[1].init.body), { email: 'a@b.c', lang: 'en' });
  });

  test('arguments go where the spec says', async () => {
    const s = stub();
    await client(s.fetch).member.updateMember({ memberuuid: 'U', first_name: 'Ann', city: undefined });
    assert.match(s.sent[0].url, /\?memberuuid=U&mgnonce=/);
    assert.deepEqual(JSON.parse(s.sent[0].init.body), { first_name: 'Ann' });
  });

  test('two calls get different nonces; the nonce can be turned off', async () => {
    const s = stub();
    const mg = client(s.fetch);
    await mg.api.validateAPI();
    await mg.api.validateAPI();
    assert.notEqual(s.sent[0].url, s.sent[1].url);
    const off = client(s.fetch, { nonce: false });
    await off.api.validateAPI();
    assert.equal(s.sent[2].url, 'https://example.com/api/request.cfm');
  });

  test('a refusal is a response', async () => {
    const s = stub('{"error":true,"statuscode":401,"subcode":101,"message":"Invalid Login"}', 401);
    const r = await client(s.fetch).member.validateMemberLogin({ userid: 'x', password: 'y' });
    assert.equal(r.ok, false);
    assert.deepEqual([r.status, r.subcode, r.message, r.httpStatus], [401, 101, 'Invalid Login', 401]);
  });

  test('an answer that is not the API is an error', async () => {
    const s = stub('<html>Bad gateway</html>', 502);
    await assert.rejects(client(s.fetch).api.validateAPI(), (e) => e instanceof MembergateError && e.httpStatus === 502 && e.body.includes('Bad gateway'));
  });

  test('a network failure is an error', async () => {
    const mg = client(async () => { throw new TypeError('fetch failed'); });
    await assert.rejects(mg.api.validateAPI(), (e) => e instanceof MembergateError && /fetch failed/.test(e.message) && e.cause instanceof TypeError);
  });

  test('a timeout is an error', async () => {
    const slow = (url, init) => new Promise((resolve, reject) => {
      init.signal.addEventListener('abort', () => {
        const e = new Error('aborted');
        e.name = 'AbortError';
        reject(e);
      });
    });
    await assert.rejects(client(slow, { timeout: 20 }).api.validateAPI(), /timed out after 20 ms/);
  });
});

describe('reading answers', () => {
  test('keys in any case; data given as JSON text is decoded', () => {
    const r = parseResponse(200, '{"Error":"false","StatusCode":"200","SubCode":"","Message":"Fine","Data":"[1,2]"}');
    assert.deepEqual([r.ok, r.status, r.subcode, r.message, r.data], [true, 200, null, 'Fine', [1, 2]]);
    assert.equal(r.raw.Message, 'Fine');
    assert.ok(!Object.keys(r).includes('raw'));
  });
  test('data that only looks like JSON is left as text', () => {
    assert.equal(parseResponse(200, '{"error":false,"data":"[not json"}').data, '[not json');
    assert.equal(parseResponse(200, '{"error":false,"data":"plain"}').data, 'plain');
  });
  test('error flags', () => {
    assert.equal(parseResponse(200, '{"error":"YES","statuscode":200}').ok, false);
    assert.equal(parseResponse(200, '{"error":1,"statuscode":200}').ok, false);
    assert.equal(parseResponse(200, '{"error":0}').ok, true);
  });
  test('no error flag: the status decides', () => {
    assert.equal(parseResponse(200, '{"statuscode":404}').ok, false);
    assert.equal(parseResponse(500, '{"statuscode":204}').ok, true);
    const r = parseResponse(403, '{"error":null,"statuscode":"x"}');
    assert.deepEqual([r.ok, r.status], [false, 403]);
  });
  test('not the API', () => {
    assert.throws(() => parseResponse(200, ''), MembergateError);
    assert.throws(() => parseResponse(200, '[1]'), MembergateError);
    assert.throws(() => parseResponse(200, '{"hello":1}'), MembergateError);
  });
});

describe('hosted sign-in', () => {
  test('pkce', async () => {
    const { codeVerifier, codeChallenge } = await pkcePair();
    assert.ok(codeVerifier.length >= 43 && codeVerifier.length <= 128);
    assert.match(codeVerifier, /^[A-Za-z0-9_-]+$/);
    assert.match(codeChallenge, /^[A-Za-z0-9_-]{43}$/);
    const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(codeVerifier));
    assert.equal(Buffer.from(digest).toString('base64url'), codeChallenge);
    assert.notEqual((await pkcePair()).codeVerifier, codeVerifier);
  });
  test('the sign-in address', () => {
    const u = signInUrl({ siteUrl: 'https://example.com/', appId: 'APP', returnUrl: 'myapp://cb', state: 's 1', codeChallenge: 'CH' });
    assert.equal(u, 'https://example.com/members/connect.cfm?app=APP&return=myapp%3A%2F%2Fcb&state=s+1&code_challenge=CH&code_challenge_method=S256');
    assert.equal(signInUrl({ siteUrl: 'https://example.com', appId: 'A', returnUrl: 'https://x.test/cb?a=1~*', state: 'z' }),
      'https://example.com/members/connect.cfm?app=A&return=https%3A%2F%2Fx.test%2Fcb%3Fa%3D1~%2A&state=z');
    assert.throws(() => signInUrl({ siteUrl: 'https://example.com', appId: 'A' }), MembergateArgumentError);
  });
});
