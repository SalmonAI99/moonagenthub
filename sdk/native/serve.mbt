///|
/// Serve one episode. The runner closes stdin after the last decision.
/// Policy state captured by the closure lives for the entire session.
pub async fn serve(policy : (@sdk.Request) -> @sdk.Action) -> Unit {
  while @stdio.stdin.read_until(b"\n") is Some(line) {
    let action = @sdk.respond(@utf8.decode(line), policy)
    @stdio.stdout.write(@utf8.encode(action + "\n"))
  }
}
