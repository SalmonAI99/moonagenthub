///|
/// Runner events are separate from untrusted agent payloads. Preserve the v1 wire format.
pub(all) enum RunnerEvent {
  Start(id~ : String, instruction~ : String)
  End(result~ : @trial.Trial, model~ : String, task_image~ : String)
}

///|
pub impl ToJson for RunnerEvent with fn to_json(self) {
  match self {
    Start(id~, instruction~) =>
      { "type": "start", "id": id, "instruction": instruction }
    End(result~, model~, task_image~) =>
      {
        "type": "end",
        "result": ToJson::to_json(result),
        "model": model,
        "task_image": task_image,
      }
  }
}
