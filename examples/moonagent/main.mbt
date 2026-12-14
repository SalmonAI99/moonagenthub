///|
/// A standalone example. Replace this with any strategy or existing program.
async fn main {
  let task = @fs.read_text(
    @env.get_env_var("MOONHARBOR_INSTRUCTION").unwrap_or("instruction.md"),
  )
  if task.contains("greeting.txt") {
    @fs.write_text("greeting.txt", "Hello, MoonBit!\n")
    println("Wrote greeting.txt")
  } else {
    println("This example only implements the greeting task.")
  }
}
