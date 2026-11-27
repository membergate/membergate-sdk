"""Live test against a dev site - every SDK runs the same nine checks (README.md "Live tests").

    MG_SITE=https://test.yoursite.com MG_PUBLIC_KEY=... MG_SECRET_KEY=... python tests/live_test.py

The key pair comes from the test site's API Keys page.  A signing mistake shows as
401/3 ("signature"), so most checks only ask that the server got past it.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'src'))
from membergate_api import Membergate, MembergateArgumentError  # noqa: E402

site = os.environ['MG_SITE']
mg = Membergate(site, os.environ['MG_PUBLIC_KEY'], os.environ['MG_SECRET_KEY'], verify_tls=os.environ.get('MG_VERIFY_TLS', '1') != '0')
passed = failed = 0


def check(name, ok, detail=''):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
    print(('PASS ' if ok else 'FAIL ') + name + (' (' + detail + ')' if detail and not ok else ''))


def signed(r):
    return not (r.status == 401 and r.subcode == 3)


def show(r):
    return '%s/%s %s' % (r.status, r.subcode, r.message)


r = mg.api.validate_api()
check('1 api.validateAPI answers 200', r.ok and r.status == 200, show(r))
r = mg.cfmbb.get_forums()
check('2 cfmbb.getForums (GET, no arguments) is signed right', signed(r) and r.status != 400, show(r))
r = mg.content.get_content(page=1, department='News & Events', contentType='a=b/c?d', searchQuery='caf\u00e9 50% "off" +more')
check('3 content.getContent with values that need encoding is signed right', signed(r), show(r))
r = mg.member.validate_member_login(userid='sdk-live-nobody', password='x "\u00e9\n\\ y', recordLogin=False)
# 112: locked after repeated failures (every SDK's test uses the same made-up user) - still signed right
check('4 member.validateMemberLogin, unknown user: 401/101 (or 112, locked)', r.status == 401 and r.subcode in (101, 112), show(r))
r = mg.member.update_member_email(memberuuid='00000000-0000-0000-0000000000000000', email='sdk-live@example.com')
check('5 member.updateMemberEmail (PATCH, query and body) is signed right', signed(r) and r.status != 400, show(r))
a, b = mg.api.validate_api(), mg.api.validate_api()
check('6 two identical calls at once both succeed (the nonce)', a.ok and b.ok, show(a) + ' | ' + show(b))
try:
    mg.member.validate_member_login(userid='x', password=None)
    check('7 a missing required argument is refused before sending', False)
except MembergateArgumentError:
    check('7 a missing required argument is refused before sending', True)
r = mg.lms.answer_quiz(memberUUID='00000000-0000-0000-0000000000000000', courseID=0, lessonID=0, quizID=0,
                       answers=[{'questionNumber': 1, 'questionId': '1', 'value': 'a'}], complete=True)
check('8 lms.answerQuiz with structured answers is signed right', signed(r), show(r))
bad = Membergate(site, os.environ['MG_PUBLIC_KEY'], 'WRONG' + os.environ['MG_SECRET_KEY'], verify_tls=os.environ.get('MG_VERIFY_TLS', '1') != '0')
r = bad.api.validate_api()
check('9 a wrong secret key gets 401/3', r.status == 401 and r.subcode == 3, show(r))
print('%d passed, %d failed' % (passed, failed))
sys.exit(1 if failed else 0)
