<cfsetting enablecfoutputonly="true" showdebugoutput="false">
<cfscript>
/*
 * Test runner: put the SDK somewhere under a webroot and call
 *     https://<host>/<path>/tests/run.cfm?k=<key>&suite=unit
 *     https://<host>/<path>/tests/run.cfm?k=<key>&suite=live
 * It needs tests/runconfig.cfm, which you write and never publish:
 *     <cfset runConfig = {key: "a long random string",
 *         live: {site: "https://dev.example.com", publicKey: "...", secretKey: "...",
 *             verifyTls: true}}>
 * Optional keys: sdkPath (the SDK root as a dotted component path, when it
 * cannot be worked out from the webroot) and vectorsPath (signing-vectors.json).
 * Output is plain text; the last line is "N passed, M failed".
 */
try {
    here = getDirectoryFromPath(getCurrentTemplatePath());
    if (!fileExists(here & "runconfig.cfm")) {
        cfcontent(reset = true, type = "text/plain");
        writeOutput("No tests/runconfig.cfm.");
        abort;
    }
    include "runconfig.cfm";
    if (!isDefined("runConfig") || !isStruct(runConfig) || !structKeyExists(runConfig, "key") || len(runConfig.key) < 16
            || !structKeyExists(url, "k") || compare(url.k, runConfig.key) != 0) {
        cfcontent(reset = true, type = "text/plain");
        writeOutput("Not allowed.");
        abort;
    }
    sdkDir = reReplace(getCanonicalPath(here & ".."), "[\/]+$", "");
    if (structKeyExists(runConfig, "sdkPath")) {
        sdkPath = runConfig.sdkPath;
    } else {
        root = reReplace(getCanonicalPath(expandPath("/")), "[\/]+$", "");
        rel = len(sdkDir) > len(root) && left(sdkDir, len(root)) == root ? mid(sdkDir, len(root) + 1, len(sdkDir)) : "";
        sdkPath = reReplace(reReplace(rel, "[\\/]+", ".", "all"), "^\.|\.$", "", "all");
    }
    vectorsPath = structKeyExists(runConfig, "vectorsPath") ? runConfig.vectorsPath
        : getCanonicalPath(sdkDir & "/../spec/signing-vectors.json");
    suiteName = structKeyExists(url, "suite") ? url.suite : "unit";
    lines = [];
    try {
        if (suiteName == "live") {
            live = runConfig.live;
            results = new LiveTest(sdkPath, vectorsPath).setSite(live.site, live.publicKey, live.secretKey,
                structKeyExists(live, "verifyTls") ? live.verifyTls : true).runLive();
        } else {
            results = new UnitTests(sdkPath, vectorsPath).run();
        }
    } catch (any e) {
        results = [{"name": "suite " & suiteName, "passed": false, "detail": e.type & ": " & e.message & " " & e.detail}];
    }
    passed = 0;
    failed = 0;
    for (res in results) {
        if (res.passed) {
            passed++;
        } else {
            failed++;
        }
        arrayAppend(lines, (res.passed ? "PASS " : "FAIL ") & res.name & (res.passed || !len(res.detail) ? "" : " (" & res.detail & ")"));
    }
    arrayAppend(lines, passed & " passed, " & failed & " failed");
    cfcontent(reset = true, type = "text/plain; charset=utf-8");
    writeOutput(arrayToList(lines, chr(10)) & chr(10));
} catch (any e) {
    cfcontent(reset = true, type = "text/plain; charset=utf-8");
    writeOutput("FAIL runner (" & e.type & ": " & e.message & " " & e.detail
        & (arrayLen(e.tagContext) ? " at " & e.tagContext[1].template & ":" & e.tagContext[1].line : "") & ")" & chr(10) & "0 passed, 1 failed" & chr(10));
}
</cfscript>
