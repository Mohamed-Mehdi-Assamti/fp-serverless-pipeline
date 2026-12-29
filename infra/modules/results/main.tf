# One item per upload: status, size, fingerprint and details (SPEC section 2).
resource "aws_dynamodb_table" "results" {
  #checkov:skip=CKV_AWS_28:Results can be rebuilt from the file for 7 days (SPEC C-7). Point-in-time recovery costs extra.
  #checkov:skip=CKV_AWS_119:Encrypted with the AWS-owned key. A customer key costs money and SPEC does not ask for one.
  name         = "${var.project}-results-${var.env}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "upload_id"

  attribute {
    name = "upload_id"
    type = "S"
  }
}
