// Live test against a dev site - every SDK runs the same nine checks (README.md "Live tests").
//
//   MG_SITE=https://test.yoursite.com MG_PUBLIC_KEY=... MG_SECRET_KEY=... node test/live_test.mjs
//
// The key pair comes from the test site's API Keys page.  A signing mistake shows as
// 401/3 ("signature"), so most checks only ask that the server got past it.
// If the site's certificate is not trusted locally, run with
// NODE_TLS_REJECT_UNAUTHORIZED=0 for the test only.
import { Membergate, MembergateArgumentError } from '../src/index.js';

const site = process.env.MG_SITE;
const publicKey = process.env.MG_PUBLIC_KEY;
const secretKey = process.env.MG_SECRET_KEY;
if (!site || !publicKey || !secretKey) {
  console.error('Set MG_SITE, MG_PUBLIC_KEY and MG_SECRET_KEY.');
  process.exit(2);
}
const mg = new Membergate({ siteUrl: site, publicKey, secretKey });
let passed = 0;
let failed = 0;

function check(name, ok, detail = '') {
  if (ok) passed++;
  else failed++;
  console.log((ok ? 'PASS ' : 'FAIL ') + name + (detail && !ok ? ' (' + detail + ')' : ''));
}
const signed = (r) => !(r.status === 401 && r.subcode === 3);
const show = (r) => r.status + '/' + r.subcode + ' ' + r.message;
const NOBODY = '00000000-0000-0000-0000000000000000';

let r = await mg.api.validateAPI();
check('1 api.validateAPI answers 200', r.ok && r.status === 200, show(r));
r = await mg.cfmbb.getForums();
check('2 cfmbb.getForums (GET, no arguments) is signed right', signed(r) && r.status !== 400, show(r));
r = await mg.content.getContent({ page: 1, department: 'News & Events', contentType: 'a=b/c?d', searchQuery: 'caf\u00e9 50% "off" +more' });
check('3 content.getContent with values that need encoding is signed right', signed(r), show(r));
r = await mg.member.validateMemberLogin({ userid: 'sdk-live-nobody', password: 'x "\u00e9\n\\ y', recordLogin: false });
// 112: locked after repeated failures (every SDK's test uses the same made-up user) - still signed right
check('4 member.validateMemberLogin, unknown user: 401/101 (or 112, locked)', r.status === 401 && (r.subcode === 101 || r.subcode === 112), show(r));
r = await mg.member.updateMemberEmail({ memberuuid: NOBODY, email: 'sdk-live@example.com' });
check('5 member.updateMemberEmail (PATCH, query and body) is signed right', signed(r) && r.status !== 400, show(r));
const [a, b] = await Promise.all([mg.api.validateAPI(), mg.api.validateAPI()]);
check('6 two identical calls at once both succeed (the nonce)', a.ok && b.ok, show(a) + ' | ' + show(b));
try {
  await mg.member.validateMemberLogin({ userid: 'x', password: null });
  check('7 a missing required argument is refused before sending', false);
} catch (e) {
  check('7 a missing required argument is refused before sending', e instanceof MembergateArgumentError, String(e));
}
r = await mg.lms.answerQuiz({
  memberUUID: NOBODY, courseID: 0, lessonID: 0, quizID: 0,
  answers: [{ questionNumber: 1, questionId: '1', value: 'a' }], complete: true,
});
check('8 lms.answerQuiz with structured answers is signed right', signed(r), show(r));
const bad = new Membergate({ siteUrl: site, publicKey, secretKey: 'WRONG' + secretKey });
r = await bad.api.validateAPI();
check('9 a wrong secret key gets 401/3', r.status === 401 && r.subcode === 3, show(r));
console.log(passed + ' passed, ' + failed + ' failed');
process.exit(failed ? 1 : 0);
