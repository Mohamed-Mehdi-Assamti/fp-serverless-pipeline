plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.40.0" # check the latest tflint-ruleset-aws release and bump
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
