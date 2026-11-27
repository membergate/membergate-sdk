/** A transport that sends nothing: it keeps each request and gives a set answer. */
component output="false" {

    public any function init(string answer = '{"ERROR":false,"STATUSCODE":200,"MESSAGE":"OK","DATA":{"a":1}}', numeric status = 200, boolean fail = false) {
        variables.answer = arguments.answer;
        variables.status = arguments.status;
        variables.fail = arguments.fail;
        this.sent = [];
        return this;
    }

    public struct function send(required struct req) {
        arrayAppend(this.sent, arguments.req);
        if (variables.fail) {
            throw(type = "Membergate.Error", message = "Could not reach #arguments.req.url#: stub failure");
        }
        return {"status": variables.status, "text": variables.answer};
    }

    /** The last request sent. */
    public struct function last() {
        return this.sent[arrayLen(this.sent)];
    }
}
