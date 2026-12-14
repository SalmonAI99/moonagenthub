///|
/// Fixed worker pool. No unbounded list of waiting tasks.
pub async fn schedule(
  count : Int32,
  concurrency : Int32,
  run : async (Int32) -> Unit,
) -> Unit {
  guard concurrency > 0 else { fail("concurrency must be positive") }
  let mut next = 0
  @async.with_task_group(fn(group) {
    for _ in 0..<concurrency.min(count) {
      group.spawn(async fn() {
        while next < count {
          let i = next
          next += 1
          run(i)
        }
      })
      |> ignore
    }
  })
}
