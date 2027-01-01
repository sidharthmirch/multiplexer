// Compile the app's Contract and drive the real Exact Runner. Only the native
// boundary is synthetic. The data seam delegates to the actual app.ts exports.
use exact_js_value::{Shape, from_json, to_json};
use exact_kernel::Kernel;
use exact_plan::{Plan, Value};
use exact_runner::{
    Answer, DataError, DataSource, Outcome, Overlaid, Request, Response, Runner, Store, Write,
};
use serde_json::{Value as Json, json};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write as _};
use std::path::Path;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

const ROOM: &str = "!send:example.test";
const OTHER_ROOM: &str = "!other:example.test";
const ORIGINAL: &str = "original draft";
const NEWER: &str = "newer draft";
const BASE: &str = "mutation sent as shape SentMessage then textQueued";
const PROJECTING: &str = "mutation sent as shape SentMessage refreshes thread then textQueued";

#[repr(u16)]
enum SendReply {
    Matched = 200,
    TimedOut = 202,
    Refused = 409,
}

struct Fixture {
    child: Child,
    input: ChildStdin,
    output: BufReader<ChildStdout>,
    shapes: HashMap<String, (Vec<Shape>, Shape)>,
    projected: usize,
}

impl Fixture {
    fn new(fixture: &Path) -> Self {
        let mut child = Command::new("bun")
            .arg(fixture)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let input = child.stdin.take().unwrap();
        let output = BufReader::new(child.stdout.take().unwrap());
        Self {
            child,
            input,
            output,
            shapes: HashMap::new(),
            projected: 0,
        }
    }

    fn call(&mut self, request: Json) -> Json {
        writeln!(self.input, "{request}").unwrap();
        self.input.flush().unwrap();
        let mut line = String::new();
        assert_ne!(self.output.read_line(&mut line).unwrap(), 0, "{request}");
        serde_json::from_str(&line).expect(&line)
    }

    fn args(&self, source: &str, args: &[Value]) -> Vec<Json> {
        let shapes = &self.shapes[source].0;
        assert_eq!(shapes.len(), args.len(), "{source}");
        args.iter()
            .zip(shapes)
            .map(|(value, shape)| to_json(value, shape).unwrap())
            .collect()
    }

    fn result(&self, source: &str, value: &Json) -> Value {
        from_json(value, &self.shapes[source].1).unwrap_or_else(|e| panic!("{source}: {e}"))
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn empty(shape: &Shape) -> Json {
    match shape {
        Shape::Number => json!(0),
        Shape::Bool => json!(false),
        Shape::String => json!(""),
        Shape::Unit | Shape::Option(_) => Json::Null,
        Shape::List(_) => json!([]),
        Shape::Record(fields) => Json::Object(
            fields
                .iter()
                .map(|(key, value)| (key.clone(), empty(value)))
                .collect(),
        ),
    }
}

impl DataSource for Fixture {
    fn bind(&mut self, plan: &Plan) {
        for source in &plan.sources {
            let start = source.params.start as usize;
            let end = start + source.params.len as usize;
            let params = plan.source_params[start..end]
                .iter()
                .map(|p| Shape::from_plan(plan, p.ty).unwrap())
                .collect();
            let result = Shape::from_plan(plan, source.ty).unwrap();
            self.shapes
                .insert(plan.str(source.name).into(), (params, result));
        }
    }

    fn query(&mut self, source: &str, _: &[Value]) -> Result<Value, DataError> {
        Err(DataError::UnknownSource(source.into()))
    }

    fn answer(
        &mut self,
        store: &mut Store,
        source: &str,
        args: &[Value],
    ) -> Result<Answer, DataError> {
        if source == "sendMessage" {
            return Ok(Answer::Later(Request::native(Vec::new())));
        }
        if !matches!(
            source,
            "currentSession"
                | "loadMessages"
                | "loadDraft"
                | "saveDraft"
                | "loadUnsent"
                | "saveUnsent"
                | "sendOrigin"
        ) {
            return Ok(Answer::Now(
                self.result(source, &empty(&self.shapes[source].1)),
            ));
        }
        let reply =
            self.call(json!({"op": "answer", "source": source, "args": self.args(source, args)}));
        if let Some(error) = reply["error"].as_str() {
            panic!("{source}: {error}");
        }
        for topic in reply["topics"].as_array().unwrap() {
            store.observe_topic(topic.as_str().unwrap());
        }
        Ok(Answer::Now(self.result(source, &reply["value"])))
    }

    fn parse(
        &mut self,
        _: &mut Store,
        source: &str,
        args: &[Value],
        outcome: Outcome,
    ) -> Result<Answer, DataError> {
        assert_eq!(source, "sendMessage");
        let Outcome::Response(response) = outcome else {
            panic!("{outcome:?}")
        };
        let reply = self.call(json!({
            "op": "answer", "source": source, "args": self.args(source, args),
            "refuse": response.status == SendReply::Refused as u16,
            "timedOut": response.status == SendReply::TimedOut as u16,
        }));
        if let Some(error) = reply["error"].as_str() {
            assert_eq!(error, "Error: synthetic local send queue refusal");
            return Err(DataError::Unavailable(error.into()));
        }
        Ok(Answer::Now(self.result(source, &reply["value"])))
    }

    fn overlay(
        &mut self,
        source: &str,
        args: &[Value],
        answer: &Value,
        writes: &[Write<'_>],
    ) -> Result<Option<Overlaid>, DataError> {
        self.projected += 1;
        let writes: Vec<_> = writes.iter().map(|w| json!({
            "id": w.id, "mutation": w.mutation, "source": w.source, "args": self.args(w.source, w.args),
            "answered": w.answered, "reply": w.reply.map(|v| to_json(v, &self.shapes[w.source].1).unwrap()),
        })).collect();
        let value = to_json(answer, &self.shapes[source].1).unwrap();
        let reply = self.call(
            json!({"op": "overlay", "source": source, "args": self.args(source, args),
                                     "value": value, "writes": writes}),
        );
        assert!(reply["error"].is_null(), "{reply}");
        let over = &reply["value"];
        Ok((!over["value"].is_null()).then(|| Overlaid {
            value: self.result(source, &over["value"]),
            keep: serde_json::from_value(over["keep"].clone()).unwrap(),
        }))
    }
}

fn row_list(runner: &Runner<Fixture>, shown: bool) -> Vec<Json> {
    let thread = if shown {
        runner.shown_resource("thread")
    } else {
        runner.resource("thread")
    };
    to_json(thread.unwrap(), &runner.data_ref().shapes["loadMessages"].1).unwrap()["messages"]
        .as_array()
        .unwrap()
        .clone()
}

fn draft(runner: &Runner<Fixture>) -> String {
    to_json(
        runner.derive("composer").unwrap(),
        &runner.data_ref().shapes["loadDraft"].1,
    )
    .unwrap()["text"]
        .as_str()
        .unwrap()
        .into()
}

fn draft_saved(runner: &mut Runner<Fixture>, expected: &str) {
    let saved = runner.data().call(json!({"op": "draft", "room": ROOM}));
    assert_eq!(
        saved["value"],
        expected,
        "{:?}",
        runner.journal().collect::<Vec<_>>()
    );
}

fn act(runner: &mut Runner<Fixture>, action: &str, text: &str) {
    runner.act(action, vec![Value::str(text)]).unwrap();
}

fn post(runner: &mut Runner<Fixture>) -> u64 {
    runner.act("post", vec![]).unwrap();
    assert_eq!(draft(runner), "");
    let requests = runner.take_requests();
    assert_eq!(requests.len(), 1, "{requests:?}");
    requests[0].ticket
}

fn complete(runner: &mut Runner<Fixture>, ticket: u64, reply: SendReply) {
    runner
        .fulfill(
            ticket,
            Outcome::Response(Response {
                status: reply as u16,
                headers: Vec::new(),
                body: Vec::new(),
            }),
        )
        .unwrap();
}

fn echo(runner: &mut Runner<Fixture>, index: usize, unmatched: bool) -> Json {
    let result = runner
        .data()
        .call(json!({"op": "echo", "index": index, "unmatched": unmatched}));
    assert!(result["error"].is_null(), "{result}");
    runner.changed(&format!("thread:{ROOM}")).unwrap();
    result["value"].clone()
}

fn tick(runner: &mut Runner<Fixture>, ms: f64) {
    runner.data().call(json!({"op": "clock", "elapsed": ms}));
    runner.advance(runner.now_ms() + ms).unwrap();
}

fn boot(plan: &Plan, fixture: &Path) -> Runner<Fixture> {
    let mut runner = Runner::boot(
        plan.clone(),
        Fixture::new(fixture),
        Kernel::with_monospace(),
        Default::default(),
        "/",
    )
    .unwrap();
    act(&mut runner, "openChat", ROOM);
    tick(&mut runner, 10.0);
    act(&mut runner, "editDraft", ORIGINAL);
    assert_eq!(draft(&runner), ORIGINAL);
    runner
}

fn accepted(plan: &Plan, fixture: &Path, projecting: bool) {
    let mut runner = boot(plan, fixture);
    let ticket = post(&mut runner);
    assert!(
        row_list(&runner, false).is_empty(),
        "raw timeline already has a row"
    );
    let shown = row_list(&runner, true);
    assert_eq!(runner.writes().len(), usize::from(projecting));
    assert_eq!(shown.len(), usize::from(projecting));
    if projecting {
        assert!(runner.data_ref().projected > 0);
        assert_eq!(runner.writes()[0].1, "sent");
        assert!(!runner.writes()[0].2);
        assert_eq!(shown[0]["state"], "sending");
        assert_eq!(shown[0]["body"], ORIGINAL);
    } else {
        assert_eq!(runner.data_ref().projected, 0);
    }

    complete(&mut runner, ticket, SendReply::Matched);
    tick(&mut runner, 20.0);
    let acknowledged = row_list(&runner, true);
    assert_eq!(acknowledged.len(), usize::from(projecting));
    if projecting {
        assert_eq!(
            acknowledged[0]["presentationId"],
            shown[0]["presentationId"]
        );
        assert_eq!(acknowledged[0]["state"], "sending");
    }
    let native = echo(&mut runner, 0, false);
    let shown = row_list(&runner, true);
    assert_eq!(shown.len(), 1);
    assert_eq!(shown[0]["event"], native["event"]);
    assert_eq!(shown[0]["presentationId"], native["presentationId"]);
    assert_eq!(shown[0]["state"], "sent");
    assert_eq!(shown[0]["body"], ORIGINAL);
    assert!(runner.writes().is_empty());
    assert_eq!(draft(&runner), "");
    draft_saved(&mut runner, "");
    println!(
        "{}",
        json!({"case": "accept", "refreshes": projecting, "pending_before_echo": projecting,
                          "sdk_rows": shown.len(), "duplicates": 0, "remaining_writes": 0})
    );
}

fn assert_cleared(runner: &mut Runner<Fixture>) {
    assert_eq!(
        row_list(runner, true).len(),
        0,
        "an accepted timeout left a visible row"
    );
    assert!(runner.writes().is_empty());
    assert_eq!(draft(runner), "");
    draft_saved(runner, "");
}

fn assert_sent(row: &Json, native: &Json, body: &str) {
    assert_eq!(row["event"], native["event"]);
    assert_eq!(row["presentationId"], native["presentationId"]);
    assert_eq!(row["state"], "sent");
    assert_eq!(row["body"], body);
}

fn timed_out(plan: &Plan, fixture: &Path, late_echo: bool) {
    let mut runner = boot(plan, fixture);
    let ticket = post(&mut runner);
    let pending = row_list(&runner, true);
    tick(&mut runner, 1001.0);
    assert_eq!(row_list(&runner, true)[0]["state"], "sending");
    complete(&mut runner, ticket, SendReply::TimedOut);
    tick(&mut runner, 20.0);
    assert_eq!(row_list(&runner, true), pending);

    tick(&mut runner, 7000.0);
    runner.changed(&format!("thread:{ROOM}")).unwrap();
    assert_eq!(row_list(&runner, true), pending);
    if late_echo {
        let native = echo(&mut runner, 0, false);
        let rows = row_list(&runner, true);
        assert_eq!(rows.len(), 1);
        assert_sent(&rows[0], &native, ORIGINAL);
        assert_eq!(rows[0]["presentationId"], pending[0]["presentationId"]);
        assert!(runner.writes().is_empty());
    } else {
        tick(&mut runner, 5000.0);
        // The native module notifies this topic when the grace period ends.
        runner.data().call(json!({"op": "expiredSendThrough"}));
        runner.changed(&format!("thread:{ROOM}")).unwrap();
        assert_cleared(&mut runner);
    }
    assert_eq!(draft(&runner), "");
    draft_saved(&mut runner, "");
    println!(
        "{}",
        json!({"case": "accepted with empty id", "late_echo": late_echo, "retained_through_8s": true,
        "sent_rows": row_list(&runner, true).len(), "stuck_pending": 0, "duplicates": 0,
        "draft_restored": false, "failed_rows": 0, "remaining_writes": 0})
    );
}

fn identical_sends(plan: &Plan, fixture: &Path) {
    let mut runner = boot(plan, fixture);
    let first = post(&mut runner);
    let first_pending_id = row_list(&runner, true)[0]["presentationId"].clone();
    tick(&mut runner, 1001.0);
    complete(&mut runner, first, SendReply::TimedOut);
    tick(&mut runner, 20.0);
    assert_eq!(row_list(&runner, true)[0]["presentationId"], first_pending_id);

    act(&mut runner, "editDraft", ORIGINAL);
    let second = post(&mut runner);
    let pending_id = row_list(&runner, true)[1]["presentationId"].clone();
    assert_ne!(pending_id, first_pending_id);
    let first_echo = echo(&mut runner, 0, true);
    let rows = row_list(&runner, true);
    assert_eq!(rows.len(), 2);
    assert_sent(&rows[0], &first_echo, ORIGINAL);
    assert_eq!(rows[1]["presentationId"], pending_id);
    assert_eq!(rows[1]["state"], "sending");

    complete(&mut runner, second, SendReply::TimedOut);
    tick(&mut runner, 20.0);
    assert_eq!(row_list(&runner, true)[1]["presentationId"], pending_id);
    let second_echo = echo(&mut runner, 1, false);
    let rows = row_list(&runner, true);
    assert_eq!(rows.len(), 2);
    assert_ne!(rows[0]["presentationId"], rows[1]["presentationId"]);
    assert_sent(&rows[0], &first_echo, ORIGINAL);
    assert_sent(&rows[1], &second_echo, ORIGINAL);
    assert_eq!(rows[1]["presentationId"], pending_id);
    assert!(runner.writes().is_empty());
    assert_eq!(draft(&runner), "");
    draft_saved(&mut runner, "");
    println!(
        "{}",
        json!({"case": "identical text sends, first timed out", "sent_rows": 2,
        "distinct_identities": true, "duplicates": 0, "remaining_writes": 0})
    );
}

fn switch_rooms(plan: &Plan, fixture: &Path) {
    let mut runner = boot(plan, fixture);
    let ticket = post(&mut runner);
    assert_eq!(row_list(&runner, true)[0]["state"], "sending");
    act(&mut runner, "openChat", OTHER_ROOM);
    tick(&mut runner, 1001.0);
    assert_eq!(runner.derive("openRoom"), Some(&Value::str(OTHER_ROOM)));
    assert!(row_list(&runner, true).is_empty());
    assert_eq!(runner.writes().len(), 1);
    complete(&mut runner, ticket, SendReply::TimedOut);
    tick(&mut runner, 20.0);
    assert_cleared(&mut runner);

    act(&mut runner, "openChat", ROOM);
    tick(&mut runner, 20.0);
    assert_eq!(runner.derive("openRoom"), Some(&Value::str(ROOM)));
    assert_cleared(&mut runner);
    let native = echo(&mut runner, 0, false);
    let rows = row_list(&runner, true);
    assert_eq!(rows.len(), 1);
    assert_sent(&rows[0], &native, ORIGINAL);
    assert!(runner.writes().is_empty());
    println!(
        "{}",
        json!({"case": "switch rooms while sending and reopen", "leaked_rows": 0,
        "sent_rows_after_reopen": 1, "duplicates": 0, "remaining_writes": 0})
    );
}

fn reply_send(plan: &Plan, fixture: &Path) {
    let mut runner = boot(plan, fixture);
    let original = post(&mut runner);
    complete(&mut runner, original, SendReply::Matched);
    tick(&mut runner, 20.0);
    let parent = echo(&mut runner, 0, false);
    let target = parent["event"].as_str().unwrap();
    act(&mut runner, "startReply", target);
    act(&mut runner, "editDraft", NEWER);
    let reply = post(&mut runner);
    let rows = row_list(&runner, true);
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[1]["state"], "sending");
    assert_eq!(rows[1]["replyEvent"], target);
    assert_eq!(rows[1]["replyBody"], ORIGINAL);

    complete(&mut runner, reply, SendReply::Matched);
    tick(&mut runner, 20.0);
    assert_eq!(row_list(&runner, true)[1]["replyEvent"], target);
    let native = echo(&mut runner, 1, false);
    let rows = row_list(&runner, true);
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0]["replyCount"].as_f64(), Some(1.0));
    assert_sent(&rows[1], &native, NEWER);
    assert_eq!(rows[1]["replyEvent"], target);
    assert_eq!(rows[1]["replyBody"], ORIGINAL);
    assert!(runner.writes().is_empty());
    assert_eq!(draft(&runner), "");
    draft_saved(&mut runner, "");
    println!(
        "{}",
        json!({"case": "reply send", "quote_preserved": true, "reply_count": 1,
        "duplicates": 0, "remaining_writes": 0})
    );
}

fn refused(plan: &Plan, fixture: &Path, next: &str) {
    let mut runner = boot(plan, fixture);
    let ticket = post(&mut runner);
    assert_eq!(row_list(&runner, true)[0]["state"], "sending");
    if next != "empty" {
        act(&mut runner, "editDraft", NEWER);
    }
    complete(&mut runner, ticket, SendReply::Refused);
    assert!(row_list(&runner, true).is_empty());
    assert!(runner.writes().is_empty());
    tick(&mut runner, 20.0);

    if next != "empty" {
        assert_eq!(draft(&runner), NEWER);
        draft_saved(&mut runner, NEWER);
        if next == "clear" {
            act(&mut runner, "editDraft", "");
        } else {
            let next = post(&mut runner);
            complete(&mut runner, next, SendReply::Matched);
            echo(&mut runner, 0, false);
        }
        tick(&mut runner, 1100.0);
    }
    assert_eq!(draft(&runner), ORIGINAL);
    draft_saved(&mut runner, ORIGINAL);
    assert!(
        row_list(&runner, true)
            .iter()
            .all(|row| row["body"] != ORIGINAL)
    );
    assert!(runner.writes().is_empty());
    println!(
        "{}",
        json!({"case": "local refusal", "newer_draft": next, "original_restored": true,
                          "false_rows": 0, "remaining_writes": 0})
    );
}

fn main() {
    let args: Vec<_> = std::env::args_os().collect();
    let contract = Path::new(&args[1]);
    let fixture = Path::new(&args[2]);
    let source = std::fs::read_to_string(contract).unwrap();
    let baseline = source.replacen(PROJECTING, BASE, 1);
    let plan = contract::compile_path_source(contract, &baseline).unwrap();
    accepted(&plan, fixture, false);
    if args.get(3).is_some_and(|mode| mode == "--baseline-only") {
        return;
    }
    let plan = contract::compile_path_source(contract, &source).unwrap();
    accepted(&plan, fixture, true);
    for next in ["empty", "clear", "send"] {
        refused(&plan, fixture, next);
    }
    timed_out(&plan, fixture, false);
    timed_out(&plan, fixture, true);
    identical_sends(&plan, fixture);
    switch_rooms(&plan, fixture);
    reply_send(&plan, fixture);
}
