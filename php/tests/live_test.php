<?php

/**
 * Live test against a dev site - every SDK runs the same nine checks (README.md "Live tests").
 *
 *     MG_SITE=https://test.yoursite.com MG_PUBLIC_KEY=... MG_SECRET_KEY=... php tests/live_test.php
 *
 * The key pair comes from the test site's API Keys page.  A signing mistake shows as
 * 401/3 ("signature"), so most checks only ask that the server got past it.
 * MG_VERIFY_TLS=0 skips certificate checks (for a dev site only).
 */

declare(strict_types=1);

require __DIR__ . '/../autoload.php';

use Membergate\Api\ArgumentException;
use Membergate\Api\Client;
use Membergate\Api\Response;

$site = (string) getenv('MG_SITE');
$public = (string) getenv('MG_PUBLIC_KEY');
$secret = (string) getenv('MG_SECRET_KEY');
$options = ['verifyTls' => getenv('MG_VERIFY_TLS') !== '0'];
$mg = new Client($site, $public, $secret, $options);
$passed = 0;
$failed = 0;

function check(string $name, bool $ok, string $detail = ''): void
{
    global $passed, $failed;
    $ok ? $passed++ : $failed++;
    echo ($ok ? 'PASS ' : 'FAIL ') . $name . ($detail !== '' && !$ok ? ' (' . $detail . ')' : '') . "\n";
}

function signed(Response $r): bool
{
    return !($r->status === 401 && $r->subcode === 3);
}

function show(Response $r): string
{
    return $r->status . '/' . ($r->subcode ?? 'None') . ' ' . $r->message;
}

$r = $mg->api->validateAPI();
check('1 api.validateAPI answers 200', $r->ok && $r->status === 200, show($r));
$r = $mg->cfmbb->getForums();
check('2 cfmbb.getForums (GET, no arguments) is signed right', signed($r) && $r->status !== 400, show($r));
$r = $mg->content->getContent(['page' => 1, 'department' => 'News & Events', 'contentType' => 'a=b/c?d', 'searchQuery' => "caf\u{e9} 50% \"off\" +more"]);
check('3 content.getContent with values that need encoding is signed right', signed($r), show($r));
$r = $mg->member->validateMemberLogin(['userid' => 'sdk-live-nobody', 'password' => "x \"\u{e9}\n\\ y", 'recordLogin' => false]);
// 112: locked after repeated failures (every SDK's test uses the same made-up user) - still signed right
check('4 member.validateMemberLogin, unknown user: 401/101 (or 112, locked)', $r->status === 401 && in_array($r->subcode, [101, 112], true), show($r));
$r = $mg->member->updateMemberEmail(['memberuuid' => '00000000-0000-0000-0000000000000000', 'email' => 'sdk-live@example.com']);
check('5 member.updateMemberEmail (PATCH, query and body) is signed right', signed($r) && $r->status !== 400, show($r));
$a = $mg->api->validateAPI();
$b = $mg->api->validateAPI();
check('6 two identical calls at once both succeed (the nonce)', $a->ok && $b->ok, show($a) . ' | ' . show($b));
try {
    $mg->member->validateMemberLogin(['userid' => 'x', 'password' => null]);
    check('7 a missing required argument is refused before sending', false);
} catch (ArgumentException) {
    check('7 a missing required argument is refused before sending', true);
}
$r = $mg->lms->answerQuiz(['memberUUID' => '00000000-0000-0000-0000000000000000', 'courseID' => 0, 'lessonID' => 0, 'quizID' => 0,
    'answers' => [['questionNumber' => 1, 'questionId' => '1', 'value' => 'a']], 'complete' => true]);
check('8 lms.answerQuiz with structured answers is signed right', signed($r), show($r));
$bad = new Client($site, $public, 'WRONG' . $secret, $options);
$r = $bad->api->validateAPI();
check('9 a wrong secret key gets 401/3', $r->status === 401 && $r->subcode === 3, show($r));
echo "$passed passed, $failed failed\n";
exit($failed ? 1 : 0);
