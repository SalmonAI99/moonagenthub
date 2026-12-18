///|
/// Where trajectory files go: a Hugging Face dataset or a local folder.
#derive(Eq, Debug)
enum TrajectoryStore {
  Dir(String)
  HuggingFace(String)
}

///|
let default_trajectory_dataset = "SalmonAI99/moonharborhub-trajectories"

///|
struct TrajectoryRefOut {
  dataset : String
  revision : String
}

///|
fn trajectory_store(value : String?) -> TrajectoryStore {
  match value {
    None => HuggingFace(default_trajectory_dataset)
    Some(v) =>
      match v.strip_prefix("file:") {
        Some(path) => Dir(path.to_owned())
        None =>
          if v.has_prefix("/") || v.has_prefix(".") {
            Dir(v)
          } else {
            HuggingFace(v)
          }
      }
  }
}

///|
fn hf_upload_args(id : String, dir : String, message : String) -> Array[String] {
  [
    "upload", id, dir, ".", "--repo-type", "dataset", "--commit-message", message,
  ]
}

///|
/// The commit sha out of a Hub `revision/main` answer (40 lowercase hex).
fn parse_revision(body : String) -> String? {
  let json = @json.parse(body) catch { _ => return None }
  match json {
    { "sha": String(sha), .. } if sha.length() == 40 &&
      sha.iter().all(c => (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) =>
      Some(sha)
    _ => None
  }
}

///|
async fn push_trajectories(
  store : TrajectoryStore,
  dir : String,
  message : String,
) -> TrajectoryRefOut {
  match store {
    Dir(path) => {
      @fs.mkdir(path, recursive=true)
      guard @process.run("cp", ["-R", dir + "/.", path + "/"]) == 0 else {
        fail("copy trajectories to \{path} failed")
      }
      { dataset: "local", revision: "local", }
    }
    HuggingFace(id) => {
      let (code, _, err) = @process.collect_output(
        "hf",
        hf_upload_args(id, dir, message),
      )
      guard code == 0 else {
        fail(
          "hf upload to \{id} failed: \{err.text().trim()}\nSet HF_TOKEN or run `hf auth login`.",
        )
      }
      let url = "https://huggingface.co/api/datasets/\{id}/revision/main"
      let args = match @env.get_env_var("HF_TOKEN") {
        Some(t) if !t.is_empty() =>
          ["-fsS", "-H", "Authorization: Bearer \{t}", url]
        _ => ["-fsS", url]
      }
      let (code, out, err) = @process.collect_output("curl", args)
      guard code == 0 else {
        fail("reading the revision of \{id} failed: \{err.text().trim()}")
      }
      match parse_revision(out.text()) {
        Some(sha) => { dataset: id, revision: sha, }
        None => fail("no commit sha in the Hub answer for \{id}")
      }
    }
  }
}

///|
/// Record where each run's trajectories live in its `run.json`.
async fn stamp_trajectories(
  data : String,
  runs : Array[PackagedRun],
  tref : TrajectoryRefOut,
) -> Unit {
  for run in runs {
    let path = "\{data}/runs/\{run.run_id}/run.json"
    let doc = @json.parse(read(path))
    let stamp : Json = {
      "dataset": tref.dataset,
      "revision": tref.revision,
      "trials": Json::array(run.trajectory_trials.map(t => Json::string(t))),
    }
    guard doc is Object(fields) else { fail("\{path} is not an object") }
    fields["trajectories"] = stamp
    @fs.write_file(path, doc.stringify(indent=2) + "\n")
  }
}
