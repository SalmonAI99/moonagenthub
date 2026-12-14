///|
test "HTML treats configuration as text" {
  let page = @viewer.render("<script>&bad</script>", [])
  assert_false(page.contains("<script>"))
  assert_true(page.contains("&lt;script&gt;&amp;bad"))
}
