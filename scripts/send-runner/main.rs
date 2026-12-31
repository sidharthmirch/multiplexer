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
const ORIGINAL: &str = "original draft";
const NEWER: &str = "newer draft";
const BASE: &str = "mutation sent as shape SentMessage then textQueued";
const PROJECTING: &str = "mutation sent as shape SentMessage refreshes thread then textQueued";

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
            "op": "answer", "source": source, "args": self.args(source, args), "refuse": response.status == 409,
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

fn complete(runner: &mut Runner<Fixture>, ticket: u64, refused: bool) {
    runner
        .fulfill(
            ticket,
            Outcome::Response(Response {
                status: if refused { 409 } else { 200 },
                headers: Vec::new(),
                body: Vec::new(),
            }),
        )
        .unwrap();
}

fn tick(runner: &mut Runner<Fixture>, ms: f64) {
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

    complete(&mut runner, ticket, false);
    tick(&mut runner, 20.0);
    assert_eq!(row_list(&runner, true).len(), usize::from(projecting));
    let id = runner.data().call(json!({"op": "echo"}))["value"].clone();
    runner.changed(&format!("thread:{ROOM}")).unwrap();
    let shown = row_list(&runner, true);
    assert_eq!(shown.len(), 1);
    assert_eq!(shown[0]["event"], "$sdk-event");
    assert_eq!(shown[0]["presentationId"], id);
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

fn refused(plan: &Plan, fixture: &Path, next: &str) {
    let mut runner = boot(plan, fixture);
    let ticket = post(&mut runner);
    assert_eq!(row_list(&runner, true)[0]["state"], "sending");
    if next != "empty" {
        act(&mut runner, "editDraft", NEWER);
    }
    complete(&mut runner, ticket, true);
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
            complete(&mut runner, next, false);
            let _ = runner.data().call(json!({"op": "echo"}));
            runner.changed(&format!("thread:{ROOM}")).unwrap();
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
}
