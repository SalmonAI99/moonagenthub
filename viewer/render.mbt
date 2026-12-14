///|
#derive(ToJson, FromJson)
pub(all) struct Trial {
  version : Int32
  id : String
  agent : String
  task : String
  image : String
  elapsed_ms : UInt64
  outcome : @engine.Outcome
  error : String
}

///|
fn escape(s : String) -> String {
  s
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
}

///|
pub fn render(config : String, trials : Array[(Trial, String)]) -> String {
  let mut passes = 0
  let mut errors = 0
  let rows = StringBuilder()
  let stats : Map[String, (Int32, Int32, Int32)] = Map([])
  for pair in trials {
    let (t, log) = pair
    let status = if t.error != "" {
      errors += 1
      "error"
    } else if t.outcome.score.passed {
      passes += 1
      "pass"
    } else {
      "fail"
    }
    let (total, ok, err) = stats.get(t.agent).unwrap_or((0, 0, 0))
    stats[t.agent] = (
      total + 1,
      if status == "pass" {
        ok + 1
      } else {
        ok
      },
      if status == "error" {
        err + 1
      } else {
        err
      },
    )
    let row =
      $|<details><summary><b class="\{status}">\{status}</b> \{escape(t.task)} · \{escape(t.agent)} <small>\{t.elapsed_ms} ms · \{t.outcome.steps} steps</small></summary>
      $|<p>\{escape(t.id)} · \{escape(t.outcome.reason)} · reward \{t.outcome.score.reward}</p><pre>\{escape(t.error + t.outcome.score.detail)}</pre><h3>Trajectory</h3><pre>\{escape(log)}</pre></details>
    rows.write_string(row)
  }
  let table = StringBuilder()
  for agent, counts in stats {
    let (total, ok, err) = counts
    let line =
      $|<tr><td>\{escape(agent)}</td><td>\{ok}/\{total}</td><td>\{err}</td><td><progress value="\{ok}" max="\{total}"></progress> \{100*ok/total}%</td></tr>
    table.write_string(line)
  }
  let n = trials.length()
  let failed = n - passes - errors
  let html =
    $|<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>MoonHarbor · Results</title>
    $|<style>body{background:#101826;color:#edf5ff;font:16px/1.6 system-ui;margin:5% auto;max-width:920px;padding:16px}h1{font-size:36px;letter-spacing:-1px}details{background:#1c273a;margin:10px 0;padding:16px;border-radius:10px}summary{cursor:pointer;overflow-wrap:anywhere}small{float:right;color:#abbfd6}pre{white-space:pre-wrap;overflow-wrap:anywhere;color:#c3d7ee}b{display:inline-block;width:65px;text-transform:uppercase;font-size:13px}.pass{color:#66ebbb}.fail{color:#ff976e}.error{color:#f0c865}</style>
    $|<h1>MoonHarbor / \{n} trials</h1><p>\{passes} passed · \{failed} failed · \{errors} errors</p>
    $|<style>table{width:100%;text-align:left;background:#152033;padding:16px;border-radius:10px}td,th{padding:6px;overflow-wrap:anywhere}progress{width:48%;accent-color:#66ebbb}</style>
    $|<table><tr><th>Agent</th><th>Passed</th><th>Errors</th><th>Success rate</th></tr>\{table.to_string()}</table>
    $|<details><summary>Run configuration</summary><pre>\{escape(config)}</pre></details>\{rows.to_string()}
  html
}
