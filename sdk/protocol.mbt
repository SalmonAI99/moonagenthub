///|
/// The runner sends a complete episode prefix to a policy on each step.
#derive(ToJson, FromJson)
pub(all) struct Turn {
  kind : String
  input : String
  output : String
  code : Int32
}

///|
#derive(ToJson, FromJson)
pub(all) struct Request {
  version : Int32
  episode : String
  instruction : String
  history : Array[Turn]
}

///|
#derive(Eq)
pub(all) enum Action {
  Shell(String)
  Model(String)
  Finish(String)
}

///|
pub fn Action::encode(self : Action) -> String {
  let (kind, input) = match self {
    Shell(s) => ("shell", s)
    Model(s) => ("model", s)
    Finish(s) => ("finish", s)
  }
  let j : Json = { "version": 1, "kind": kind, "input": input }
  j.stringify()
}

///|
pub fn decode(text : String) -> Action raise {
  match @json.parse(text) {
    { "version": 1, "kind": String(k), "input": String(s), .. } =>
      match k {
        "shell" => Shell(s)
        "model" => Model(s)
        "finish" => Finish(s)
        _ => fail("unsupported action: " + k)
      }
    _ => fail("expected a v1 action {version,kind,input}")
  }
}

///|
/// Single-request entry point for an external agent.
pub fn respond(text : String, policy : (Request) -> Action) -> String raise {
  let req : Request = @json.from_json(@json.parse(text))
  guard req.version == 1 else { fail("unsupported request version") }
  policy(req).encode()
}
