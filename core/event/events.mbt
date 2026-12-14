///|
/// Log adapter: preserve arbitrary output, including partial JSON from timeouts.
/// Never interpret an agent log as a verifier result or harness event.
pub fn adapt(line : String) -> Json {
  let payload = @json.parse(line) catch { _ => Json::string(line) }
  { "type": "agent", "data": payload }
}
