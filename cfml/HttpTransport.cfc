/**
 * Sends one request with cfhttp.  The Membergate client uses this unless it is
 * given another transport: any object with a send(req) method that returns
 * {status: HTTP status code, text: the answer's body}.
 *
 * req is {method, url, headers: {name: value}, body: string ("" for GET), timeout}.
 * A failure to get any answer throws Membergate.Error.
 */
component output="false" {

    public any function init(string userAgent = "membergate-api-cfml") {
        variables.userAgent = arguments.userAgent;
        return this;
    }

    public struct function send(required struct req) {
        var res = {};
        try {
            cfhttp(url = arguments.req.url, method = arguments.req.method, timeout = arguments.req.timeout,
                   charset = "utf-8", result = "res", redirect = false, throwOnError = false,
                   getAsBinary = "never", userAgent = variables.userAgent) {
                for (var name in arguments.req.headers) {
                    cfhttpparam(type = "header", name = name, value = arguments.req.headers[name]);
                }
                if (arguments.req.method != "GET") {
                    cfhttpparam(type = "body", value = arguments.req.body);
                }
            }
        } catch (any e) {
            throw(type = "Membergate.Error", message = "Could not reach #arguments.req.url#: #e.message#");
        }
        var status = 0;
        if (structKeyExists(res, "status_code") && isNumeric(res.status_code)) {
            status = int(res.status_code);
        } else if (structKeyExists(res, "statusCode")) {
            status = val(listFirst(res.statusCode, " "));
        }
        if (status < 100) {
            var why = structKeyExists(res, "errorDetail") && len(res.errorDetail) ? res.errorDetail : (structKeyExists(res, "statusCode") ? res.statusCode : "no answer");
            throw(type = "Membergate.Error", message = "Could not reach #arguments.req.url#: #why#");
        }
        var text = structKeyExists(res, "fileContent") ? res.fileContent : "";
        if (isBinary(text)) {
            text = charsetEncode(text, "utf-8");
        } else if (!isSimpleValue(text)) {
            text = text.toString("utf-8");
        }
        return {"status": status, "text": text};
    }
}
