///|
/// Only exit 1 means a wrong answer. Other verifier failures are errors.
pub async fn verify(name : String, file : String) -> @score.Score {
  let (code, out, err) = @docker.docker(
    ["exec", "-i", name, "/bin/sh", "-eu"],
    input=file,
  )
  guard code == 0 || code == 1 else { fail("verifier error: " + err + out) }
  {
    passed: code == 0,
    reward: if code == 0 {
      1.0
    } else {
      0.0
    },
    detail: out + err,
  }
}
