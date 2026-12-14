///|
async fn read(path : String) -> String {
  @fs.read_file(path).text()
}
