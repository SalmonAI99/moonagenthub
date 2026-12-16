///|
/// One saved trial with its raw trajectory and optional per-test report.
pub(all) struct Row {
  trial : @trial.Trial
  log : String
  cases : Array[@score.Case]
}

///|
fn escape(s : String) -> String {
  s
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
}

///|
/// Tasks are stored as dataset paths; show the directory name.
pub fn task_name(path : String) -> String {
  let parts = path.split("/").filter(p => !p.is_empty()).collect()
  match parts.last() {
    Some(name) => name.to_owned()
    None => path
  }
}

///|
fn percent(x : Double) -> String {
  let tenths = (x * 1000.0 + 0.5).floor().to_int()
  "\{tenths / 10}.\{tenths % 10}%"
}

///|
fn status_class(t : @trial.Trial) -> String {
  match t.status() {
    Error(_) => "error"
    Passed => "pass"
    Failed => "fail"
  }
}

///|
/// Graded score in [0, 1]: test pass fraction when a report exists.
fn score_of(t : @trial.Trial) -> Double {
  match t.status() {
    Error(_) => 0.0
    _ => t.outcome.score.reward
  }
}

///|
/// Compact label for a trial: `412/733` with a report, otherwise its status.
fn tests_label(t : @trial.Trial) -> String {
  match (t.status(), t.outcome.score.tests) {
    (Error(_), _) => "error"
    (_, Some(c)) => "\{c.passed}/\{c.passed + c.failed}"
    (Passed, None) => "pass"
    (_, None) => "fail"
  }
}

///|
fn bar(x : Double) -> String {
  "<span class=\"bar\"><i style=\"width:\{percent(x)}\"></i></span>"
}

///|
/// Background for a matrix cell, interpolated from red (0) to green (1).
fn heat(x : Double, error : Bool) -> String {
  if error {
    return "background:#4a3b12"
  }
  let hue = (x * 120.0).floor().to_int()
  "background:hsl(\{hue} 55% 30%)"
}

///|
priv struct Agg {
  mut trials : Int32
  mut solved : Int32
  mut errors : Int32
  mut score : Double
  mut passed : Int32
  mut graded : Int32
}

///|
fn Agg::new() -> Agg {
  { trials: 0, solved: 0, errors: 0, score: 0.0, passed: 0, graded: 0, }
}

///|
fn Agg::add(self : Agg, t : @trial.Trial) -> Unit {
  self.trials += 1
  self.score += score_of(t)
  match t.status() {
    Error(_) => self.errors += 1
    Passed => self.solved += 1
    Failed => ()
  }
  if t.outcome.score.tests is Some(c) {
    self.passed += c.passed
    self.graded += c.passed + c.failed
  }
}

///|
fn Agg::mean(self : Agg) -> Double {
  if self.trials == 0 {
    0.0
  } else {
    self.score / self.trials.to_double()
  }
}

///|
/// Group cases by suite. Suites with failures come first and start open.
fn tests_html(cases : Array[@score.Case]) -> String {
  if cases.is_empty() {
    return ""
  }
  let order : Array[String] = []
  let groups : Map[String, Array[@score.Case]] = Map([])
  for c in cases {
    let key = if c.suite.is_empty() { "tests" } else { c.suite }
    match groups.get(key) {
      Some(list) => list.push(c)
      None => {
        order.push(key)
        groups[key] = [c]
      }
    }
  }
  let failing = (key : String) => {
    groups[key].iter().any(c => c.status != Passed)
  }
  order.sort_by((a, b) => {
    let fa = failing(a)
    let fb = failing(b)
    if fa == fb {
      a.compare(b)
    } else if fa {
      -1
    } else {
      1
    }
  })
  let out = StringBuilder()
  out.write_string(
    "<h3>Tests</h3><input class=\"filter\" placeholder=\"Filter tests…\">",
  )
  for key in order {
    let list = groups[key]
    let ok = list.iter().filter(c => c.status == Passed).count()
    let skipped = list.iter().filter(c => c.status == Skipped).count()
    let graded = list.length() - skipped
    let open = if ok < graded { " open" } else { "" }
    let note = if skipped > 0 { " · \{skipped} skipped" } else { "" }
    out.write_string(
      "<details class=\"suite\"\{open}><summary>\{escape(key)} <small>\{ok}/\{graded}\{note}</small></summary><ul>",
    )
    // Failures first, then skipped, then passes.
    for want in [@score.Failed, Skipped, Passed] {
      for c in list {
        guard c.status == want else { continue }
        let cls = match c.status {
          Passed => "pass"
          Failed => "fail"
          Skipped => "skip"
        }
        let msg = if c.message.is_empty() {
          ""
        } else {
          "<pre>\{escape(c.message)}</pre>"
        }
        out.write_string(
          "<li class=\"t \{cls}\" data-name=\"\{escape(c.name.to_lower())}\">\{escape(c.name)}\{msg}</li>",
        )
      }
    }
    out.write_string("</ul></details>")
  }
  out.to_string()
}

///|
let style : String =
  #|:root{--bg:#101826;--card:#1c273a;--muted:#abbfd6;--pass:#66ebbb;--fail:#ff976e;--err:#f0c865}
  #|body{background:var(--bg);color:#edf5ff;font:15px/1.55 system-ui;margin:4% auto;max-width:1100px;padding:16px}
  #|h1{font-size:32px;letter-spacing:-1px;margin:0 0 4px}h2{margin-top:32px}h3{margin:14px 0 6px;font-size:15px}
  #|.kpis{display:flex;gap:12px;flex-wrap:wrap;margin:16px 0}.kpi{background:var(--card);border-radius:10px;padding:10px 16px;min-width:120px}
  #|.kpi b{display:block;font-size:24px}.kpi span{color:var(--muted);font-size:13px}
  #|table{width:100%;border-collapse:collapse;background:#152033;border-radius:10px;overflow:hidden}
  #|td,th{padding:7px 10px;text-align:left;overflow-wrap:anywhere}th{color:var(--muted);font-weight:500;font-size:13px}
  #|tr+tr td{border-top:1px solid #22304a}.num{text-align:right;font-variant-numeric:tabular-nums}
  #|.matrix td.cell{text-align:center;font-variant-numeric:tabular-nums;font-size:13px}.matrix a{color:#fff;text-decoration:none;display:block}
  #|.bar{display:inline-block;width:110px;height:8px;background:#2a3850;border-radius:4px;vertical-align:middle;margin-right:8px;overflow:hidden}
  #|.bar i{display:block;height:100%;background:var(--pass)}
  #|details{background:var(--card);margin:10px 0;padding:12px 16px;border-radius:10px}details details{background:#152033;margin:6px 0;padding:8px 12px}
  #|summary{cursor:pointer;overflow-wrap:anywhere}small{color:var(--muted)}summary small.r{float:right}
  #|pre{white-space:pre-wrap;overflow-wrap:anywhere;color:#c3d7ee;font-size:12.5px;max-height:420px;overflow:auto;margin:4px 0}
  #|b.s{display:inline-block;width:56px;text-transform:uppercase;font-size:12px}.pass{color:var(--pass)}.fail{color:var(--fail)}.error{color:var(--err)}.skip{color:var(--muted)}
  #|ul{list-style:none;padding:0;margin:4px 0}li.t{padding:2px 0 2px 18px;position:relative;font-size:13.5px}
  #|li.t:before{content:"●";position:absolute;left:0;font-size:10px;top:5px}li.t.pass{color:#cfe}li.t.pass:before{color:var(--pass)}
  #|li.t.fail:before{color:var(--fail)}li.t.skip:before{color:var(--muted)}
  #|.filter{background:#101826;border:1px solid #2a3850;color:inherit;border-radius:6px;padding:4px 8px;width:260px;margin-bottom:6px}
  #|.trials-filter{margin:6px 0 0}.trials-filter label{margin-right:14px;color:var(--muted);font-size:13px;cursor:pointer}

///|
/// Filters only hide markup; the page reads fine without JavaScript.
let script : String =
  #|<script>
  #|document.querySelectorAll('.filter').forEach(function(box){box.addEventListener('input',function(){
  #|var q=box.value.toLowerCase();box.parentNode.querySelectorAll('li.t').forEach(function(li){
  #|li.style.display=li.dataset.name.indexOf(q)<0?'none':'';});});});
  #|document.querySelectorAll('.trials-filter input').forEach(function(cb){cb.addEventListener('change',function(){
  #|var show={};document.querySelectorAll('.trials-filter input').forEach(function(c){show[c.value]=c.checked;});
  #|document.querySelectorAll('details.trial').forEach(function(d){d.style.display=show[d.dataset.status]?'':'none';});});});
  #|</script>

///|
pub fn render(config : String, rows : Array[Row]) -> String {
  let agents : Array[String] = []
  let tasks : Array[String] = []
  let by_agent : Map[String, Agg] = Map([])
  let cells : Map[String, Agg] = Map([])
  let first : Map[String, String] = Map([])
  let total = Agg::new()
  for row in rows {
    let t = row.trial
    let task = task_name(t.task)
    if !by_agent.contains(t.agent) {
      agents.push(t.agent)
      by_agent[t.agent] = Agg::new()
    }
    if !tasks.contains(task) {
      tasks.push(task)
    }
    by_agent[t.agent].add(t)
    total.add(t)
    let key = t.agent + "\u{0}" + task
    if !cells.contains(key) {
      cells[key] = Agg::new()
      first[key] = t.id
    }
    cells[key].add(t)
  }
  tasks.sort()
  let failed = total.trials - total.solved - total.errors

  // Key figures
  let kpis = StringBuilder()
  let kpi = (value : String, label : String) => {
    kpis.write_string(
      "<div class=\"kpi\"><b>\{value}</b><span>\{label}</span></div>",
    )
  }
  kpi(percent(total.mean()), "mean score")
  kpi("\{total.solved}/\{total.trials}", "fully solved")
  if total.graded > 0 {
    kpi("\{total.passed}/\{total.graded}", "tests passed")
  }
  kpi("\{failed}", "failed")
  kpi("\{total.errors}", "harness errors")

  // Agent leaderboard, best mean score first
  let ranked = agents.copy()
  ranked.sort_by((a, b) => by_agent[b].mean().compare(by_agent[a].mean()))
  let board = StringBuilder()
  for agent in ranked {
    let a = by_agent[agent]
    let tests = if a.graded > 0 { "\{a.passed}/\{a.graded}" } else { "—" }
    board.write_string(
      "<tr><td>\{escape(agent)}</td><td>\{bar(a.mean())}\{percent(a.mean())}</td><td class=\"num\">\{a.solved}/\{a.trials}</td><td class=\"num\">\{tests}</td><td class=\"num\">\{a.errors}</td></tr>",
    )
  }

  // Task × agent matrix; each cell links to its first trial
  let matrix = StringBuilder()
  matrix.write_string("<tr><th>Task</th>")
  for agent in ranked {
    matrix.write_string("<th>\{escape(agent)}</th>")
  }
  matrix.write_string("</tr>")
  for task in tasks {
    matrix.write_string("<tr><td>\{escape(task)}</td>")
    for agent in ranked {
      let key = agent + "\u{0}" + task
      match cells.get(key) {
        None => matrix.write_string("<td class=\"cell\">—</td>")
        Some(c) => {
          let label = if c.errors == c.trials {
            "error"
          } else if c.graded > 0 {
            "\{c.passed}/\{c.graded}"
          } else {
            "\{c.solved}/\{c.trials}"
          }
          let samples = if c.trials > 1 { " ×\{c.trials}" } else { "" }
          matrix.write_string(
            "<td class=\"cell\" style=\"\{heat(c.mean(), c.errors == c.trials)}\" title=\"\{percent(c.mean())}\"><a href=\"#\{escape(first[key])}\">\{label}\{samples}</a></td>",
          )
        }
      }
    }
    matrix.write_string("</tr>")
  }

  // Trials, sorted by task, then agent
  let ordered = rows.copy()
  ordered.sort_by((a, b) => {
    let c = task_name(a.trial.task).compare(task_name(b.trial.task))
    if c != 0 {
      c
    } else {
      a.trial.agent.compare(b.trial.agent)
    }
  })
  let trials = StringBuilder()
  for row in ordered {
    let t = row.trial
    let status = status_class(t)
    let detail = t.error + t.outcome.score.detail
    let head =
      $|<details class="trial" id="\{escape(t.id)}" data-status="\{status}"><summary><b class="s \{status}">\{status}</b> \{escape(task_name(t.task))} · \{escape(t.agent)} <small class="r">\{tests_label(t)} · \{t.elapsed_ms} ms · \{t.outcome.steps} steps</small></summary>
      $|<p><small>\{escape(t.id)} · \{escape(t.outcome.reason)} · score \{percent(score_of(t))} · \{escape(t.task)}</small></p>
    trials.write_string(head)
    trials.write_string(tests_html(row.cases))
    if !detail.is_empty() {
      trials.write_string(
        "<h3>Verifier output</h3><pre>\{escape(detail)}</pre>",
      )
    }
    trials.write_string(
      "<details><summary>Trajectory</summary><pre>\{escape(row.log)}</pre></details></details>",
    )
  }
  let n = rows.length()
  let page =
    $|<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>MoonHarbor · Results</title>
    $|<style>\{style}</style>
    $|<h1>MoonHarbor results</h1><small>\{n} trials · \{agents.length()} agents · \{tasks.length()} tasks. Score is the fraction of tests passed when the verifier reports tests, otherwise 1 for a pass.</small>
    $|<div class="kpis">\{kpis.to_string()}</div>
    $|<h2>Agents</h2><table><tr><th>Agent</th><th>Mean score</th><th class="num">Solved</th><th class="num">Tests passed</th><th class="num">Errors</th></tr>\{board.to_string()}</table>
    $|<h2>Tasks</h2><table class="matrix">\{matrix.to_string()}</table>
    $|<h2>Trials</h2><div class="trials-filter"><label><input type="checkbox" value="pass" checked> pass</label><label><input type="checkbox" value="fail" checked> fail</label><label><input type="checkbox" value="error" checked> error</label></div>
    $|\{trials.to_string()}
    $|<details><summary>Run configuration</summary><pre>\{escape(config)}</pre></details>
    $|\{script}
  page
}
