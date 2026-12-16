///|
#derive(ToJson, FromJson)
pub(all) struct Score {
  passed : Bool
  reward : Double
  detail : String
  /// Present only when the verifier wrote a test report. Saved results
  /// without this field remain readable.
  tests : Tests?
}

///|
/// Test counts from a verifier report. The full list is stored next to
/// result.json as tests.json, so result.json and rollouts stay small.
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct Tests {
  total : Int32
  passed : Int32
  failed : Int32
  skipped : Int32
}

///|
/// One test case in a verifier report (tests.json, version 1).
#derive(ToJson, FromJson, Eq, Debug)
pub(all) struct Case {
  /// Grouping such as a test file or module; may be empty.
  suite : String
  name : String
  status : Status
  /// Bounded diagnostic; verifiers may leave it empty to keep tests private.
  message : String
}

///|
#derive(Eq, Debug)
pub(all) enum Status {
  Passed
  Failed
  Skipped
}

///|
pub impl ToJson for Status with fn to_json(self) {
  match self {
    Passed => "passed"
    Failed => "failed"
    Skipped => "skipped"
  }
}

///|
pub impl FromJson for Status with fn from_json(json, path) {
  match json {
    "passed" => Passed
    "failed" => Failed
    "skipped" => Skipped
    _ =>
      raise @json.JsonDecodeError(
        (path, "expected \"passed\", \"failed\" or \"skipped\""),
      )
  }
}

///|
/// A verifier report: `{"version": 1, "tests": [Case, ...]}`.
#derive(ToJson, FromJson, Debug)
pub(all) struct Report {
  version : Int32
  tests : Array[Case]
}

///|
let max_cases = 100000

///|
let max_message = 2000

///|
/// Validate an untrusted report and bound its diagnostics.
pub fn Report::parse(text : String) -> Report raise {
  let report : Report = @json.from_json(@json.parse(text))
  guard report.version == 1 else { fail("unsupported test report version") }
  guard report.tests.length() <= max_cases else {
    fail("test report has too many cases")
  }
  let tests = report.tests.map(c => {
    guard !c.name.is_empty() else { fail("test report case without a name") }
    if c.message.length() <= max_message {
      c
    } else {
      let head = String::from_array(
        c.message.iter().take(max_message).collect(),
      )
      { ..c, message: head + "…", }
    }
  })
  { version: 1, tests, }
}

///|
pub fn Report::counts(self : Report) -> Tests {
  let mut passed = 0
  let mut failed = 0
  let mut skipped = 0
  for c in self.tests {
    match c.status {
      Passed => passed += 1
      Failed => failed += 1
      Skipped => skipped += 1
    }
  }
  { total: self.tests.length(), passed, failed, skipped, }
}

///|
/// Fraction of graded (non-skipped) tests that passed; 0 when nothing ran.
pub fn Tests::fraction(self : Tests) -> Double {
  let graded = self.passed + self.failed
  if graded == 0 {
    0.0
  } else {
    self.passed.to_double() / graded.to_double()
  }
}

///|
/// Counts from the last `moon test` summary line in verifier output
/// ("Total tests: 98, passed: 94, failed: 4."). The fallback for verifiers
/// that print results but write no per-test report.
pub fn Tests::from_summary(text : String) -> Tests? {
  let mut found : Tests? = None
  for line in text.split("\n") {
    guard line.trim().strip_prefix("Total tests: ") is Some(rest) else {
      continue
    }
    let parts = rest
      .trim_end(chars=".")
      .split(", ")
      .map(p => p.trim().to_owned())
      .collect()
    guard parts is [total, passed, failed] &&
      passed.strip_prefix("passed: ") is Some(passed) &&
      failed.strip_prefix("failed: ") is Some(failed) else {
      continue
    }
    let counts = Some(
      (
        @string.parse_int(total),
        @string.parse_int(passed),
        @string.parse_int(failed),
      ),
    ) catch {
      _ => None
    }
    guard counts is Some((total, passed, failed)) &&
      total >= 0 &&
      passed >= 0 &&
      failed >= 0 &&
      passed + failed <= total else {
      continue
    }
    found = Some({ total, passed, failed, skipped: total - passed - failed, })
  }
  found
}
