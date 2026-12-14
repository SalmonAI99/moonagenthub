///|
#derive(ToJson, FromJson)
pub(all) struct Outcome {
  reason : String
  steps : Int32
  score : @score.Score
}

///|
#derive(ToJson, FromJson)
pub(all) struct Trial {
  version : Int32
  id : String
  agent : String
  task : String
  image : String
  elapsed_ms : UInt64
  outcome : Outcome
  error : String
}
