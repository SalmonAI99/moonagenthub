///|
#derive(ToJson)
pub(all) struct Config {
  dataset : String
  agents : Array[String]
  model : String
  concurrency : Int32
  samples : Int32
  timeout : Int32
  steps : Int32
  network : Bool
  inference_only : Bool
  forward : Array[String]
}

///|
#derive(ToJson)
pub(all) struct Agent {
  name : String
  image : String
  transport : Transport
}

///|
#derive(ToJson)
pub(all) enum Transport {
  Builtin
  Local(String)
  Docker
}
