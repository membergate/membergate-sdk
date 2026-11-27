/**
 * Live test against a dev site - every SDK runs the same checks.  The key comes
 * from the test site's API Keys page.  A signing mistake shows as 401/3 ("signature"),
 * so most checks only ask that the server got past it.
 */
component extends="Suite" output="false" {

    public any function setSite(required string site, required string publicKey, required string secretKey, boolean verifyTls = true) {
        variables.verifyTls = arguments.verifyTls;
        variables.site = arguments.site;
        variables.publicKey = arguments.publicKey;
        variables.secretKey = arguments.secretKey;
        return this;
    }

    private boolean function signed(required struct r) {
        return !(arguments.r.status == 401 && arguments.r.subcode == 3);
    }

    private string function shown(required struct r) {
        return arguments.r.status & "/" & arguments.r.subcode & " " & arguments.r.message;
    }

    private void function check(required string name, required boolean ok, string detail = "") {
        record(arguments.name, arguments.ok, arguments.ok ? "" : arguments.detail);
    }

    /** Runs the nine checks in order (not run() - the order matters to the reader). */
    public array function runLive() {
        var mg = sdk("Membergate").init(siteUrl = variables.site, publicKey = variables.publicKey, secretKey = variables.secretKey, verifyTls = variables.verifyTls);
        var r = mg.api.validateAPI();
        check("1 api.validateAPI answers 200", r.ok && r.status == 200, shown(r));

        r = mg.cfmbb.getForums();
        check("2 cfmbb.getForums (GET, no arguments) is signed right", signed(r) && r.status != 400, shown(r));

        r = mg.content.getContent(page = 1, department = "News & Events", contentType = "a=b/c?d",
            searchQuery = "caf" & chr(233) & " 50% ""off"" +more");
        check("3 content.getContent with values that need encoding is signed right", signed(r), shown(r));

        r = mg.member.validateMemberLogin(userid = "sdk-live-nobody", password = "x """ & chr(233) & chr(10) & "\ y", recordLogin = false);
        check("4 member.validateMemberLogin, unknown user: 401/101", r.status == 401 && r.subcode == 101, shown(r));

        r = mg.member.updateMemberEmail(memberuuid = "00000000-0000-0000-0000000000000000", email = "sdk-live@example.com");
        check("5 member.updateMemberEmail (PATCH, query and body) is signed right", signed(r) && r.status != 400, shown(r));

        var a = mg.api.validateAPI();
        var b = mg.api.validateAPI();
        check("6 two identical calls at once both succeed (the nonce)", a.ok && b.ok, shown(a) & " | " & shown(b));

        try {
            mg.member.validateMemberLogin(userid = "x", password = javacast("null", ""));
            check("7 a missing required argument is refused before sending", false);
        } catch (Membergate.ArgumentError e) {
            check("7 a missing required argument is refused before sending", true);
        }

        var answer = [:];
        answer["questionNumber"] = 1;
        answer["questionId"] = "1";
        answer["value"] = "a";
        r = mg.lms.answerQuiz(memberUUID = "00000000-0000-0000-0000000000000000", courseID = 0, lessonID = 0, quizID = 0,
            answers = [answer], complete = true);
        check("8 lms.answerQuiz with structured answers is signed right", signed(r), shown(r));

        var bad = sdk("Membergate").init(siteUrl = variables.site, publicKey = variables.publicKey, secretKey = "WRONG" & variables.secretKey, verifyTls = variables.verifyTls);
        r = bad.api.validateAPI();
        check("9 a wrong secret key gets 401/3", r.status == 401 && r.subcode == 3, shown(r));
        return variables.results;
    }
}
