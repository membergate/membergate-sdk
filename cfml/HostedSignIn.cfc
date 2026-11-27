/**
 * Hosted sign-in helpers: a PKCE pair (RFC 7636, S256) and the address to send
 * a member to.  The member signs in on the site, which sends their browser to
 * your return address with ?code=...&state=...; exchange the code with
 * mg.member.exchangeSignInCode(code=..., code_verifier=..., return_url=...).
 *
 * Usable on its own (new HostedSignIn()) or through a client
 * (mg.pkcePair(), mg.signInUrl(...)).
 */
component output="false" {

    public any function init() {
        variables.signing = new Signing();
        return this;
    }

    /** {verifier, challenge}: keep the verifier (in the session, say) and send the challenge. */
    public struct function pkcePair() {
        // 48 random bytes -> 64 base64url characters, no padding.
        var verifier = base64Url(binaryDecode(variables.signing.randomHex(48), "hex"));
        return {"verifier": verifier, "challenge": challengeFor(verifier)};
    }

    /** The S256 code challenge for a verifier: base64url(SHA-256(verifier)), no padding. */
    public string function challengeFor(required string verifier) {
        return base64Url(binaryDecode(hash(arguments.verifier, "SHA-256", "us-ascii"), "hex"));
    }

    /** Where to send a member for hosted sign-in. */
    public string function signInUrl(required string siteUrl, required string appId, required string returnUrl, required string state, string codeChallenge = "") {
        var params = [["app", arguments.appId], ["return", arguments.returnUrl], ["state", arguments.state]];
        if (len(arguments.codeChallenge)) {
            arrayAppend(params, ["code_challenge", arguments.codeChallenge]);
            arrayAppend(params, ["code_challenge_method", "S256"]);
        }
        var parts = [];
        for (var p in params) {
            arrayAppend(parts, formEncode(p[1]) & "=" & formEncode(p[2]));
        }
        return reReplace(arguments.siteUrl, "/+$", "") & "/members/connect.cfm?" & arrayToList(parts, "&");
    }

    private string function base64Url(required binary bytes) {
        var s = binaryEncode(arguments.bytes, "base64");
        s = replace(s, "+", "-", "all");
        s = replace(s, "/", "_", "all");
        return reReplace(s, "=+$", "");
    }

    /** Form encoding as browsers and Python's urlencode do it: RFC 3986, with spaces as "+". */
    private string function formEncode(required string value) {
        return replace(variables.signing.encodeComponent(arguments.value), "%20", "+", "all");
    }
}
