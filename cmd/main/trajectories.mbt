///|
/// Where trajectory files go: a Hugging Face dataset or a local folder.
#derive(Eq, Debug)
enum TrajectoryStore {
  Dir(String)
  HuggingFace(String)
}

///|
let default_trajectory_dataset = "thomasiloveyousomuch/moonbitlangbench2.0"

///|
struct TrajectoryRefOut {
  dataset : String
  revision : String
}

///|
fn trajectory_store(value : String?) -> TrajectoryStore {
  match value {
    None | Some("") => HuggingFace(default_trajectory_dataset)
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
/// The Hugging Face token: HF_TOKEN, else the file `hf auth login` wrote
/// (`HF_TOKEN_PATH`, or `<HF_HOME or ~/.cache/huggingface>/token`).
async fn hf_token(
  env_token : String?,
  token_path : String?,
  hf_home : String?,
  home : String?,
) -> String? {
  match env_token {
    Some(t) if !t.trim().is_empty() => return Some(t.trim().to_owned())
    _ => ()
  }
  let path = match (token_path, hf_home, home) {
    (Some(p), _, _) if !p.is_empty() => p
    (_, Some(h), _) if !h.is_empty() => h + "/token"
    (_, _, Some(h)) if !h.is_empty() => h + "/.cache/huggingface/token"
    _ => return None
  }
  guard @fs.can_read(path) else { return None }
  let t = read(path).trim().to_owned()
  if t.is_empty() {
    None
  } else {
    Some(t)
  }
}

///|
/// `hf_exe`, `curl_exe` and `token` (`Some(None)`: no token) let tests replace
/// the tools and the token lookup.
async fn push_trajectories(
  store : TrajectoryStore,
  dir : String,
  message : String,
  hf_exe~ : String = "hf",
  curl_exe~ : String = "curl",
  token? : String?,
) -> TrajectoryRefOut {
  match store {
    Dir(path) => {
      guard @process.run("mkdir", ["-p", path]) == 0 else {
        fail("create \{path} failed")
      }
      guard @process.run("cp", ["-R", dir + "/.", path + "/"]) == 0 else {
        fail("copy trajectories to \{path} failed")
      }
      { dataset: "local", revision: "local", }
    }
    HuggingFace(id) => {
      let (code, _, err) = @process.collect_output(
        hf_exe,
        hf_upload_args(id, dir, message),
      )
      guard code == 0 else {
        fail(
          "hf upload to \{id} failed: \{err.text().trim()}\nSet HF_TOKEN or run `hf auth login`.",
        )
      }
      let url = "https://huggingface.co/api/datasets/\{id}/revision/main"
      let token = match token {
        Some(t) => t
        None =>
          hf_token(
            @env.get_env_var("HF_TOKEN"),
            @env.get_env_var("HF_TOKEN_PATH"),
            @env.get_env_var("HF_HOME"),
            @env.get_env_var("HOME"),
          )
      }
      // The header goes through a private file so the token never appears in
      // the process list.
      let (code, out, err) = match token {
        Some(t) => {
          let tmp = @fs.tmpdir(prefix="mh-hf-")
          defer @fs.rmdir(tmp, recursive=true)
          @fs.write_file(tmp + "/header", "")
          guard @process.run("chmod", ["600", tmp + "/header"]) == 0 else {
            fail("chmod of the header file failed")
          }
          @fs.write_file(tmp + "/header", "Authorization: Bearer \{t}\n")
          @process.collect_output(curl_exe, [
            "-fsS",
            "-H",
            "@" + tmp + "/header",
            url,
          ])
        }
        None => @process.collect_output(curl_exe, ["-fsS", url])
      }
      guard code == 0 else {
        fail(
          "reading the revision of \{id} failed (is the token valid? set HF_TOKEN or run `hf auth login` for private datasets): \{err.text().trim()}",
        )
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
