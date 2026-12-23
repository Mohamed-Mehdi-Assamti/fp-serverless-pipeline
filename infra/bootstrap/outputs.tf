output "state_bucket" {
  description = "Put this in infra/envs/<env>/backend.hcl"
  value       = aws_s3_bucket.state.bucket
}

output "plan_role_arn" {
  description = "GitHub repo variable AWS_PLAN_ROLE_ARN"
  value       = aws_iam_role.plan.arn
}

output "apply_role_arns" {
  description = "Per environment: GitHub environment variable AWS_APPLY_ROLE_ARN"
  value       = { for env, role in aws_iam_role.apply : env => role.arn }
}

output "workload_boundary_arn" {
  description = "Pass to every module that creates an IAM role"
  value       = aws_iam_policy.workload_boundary.arn
}

output "workload_role_path" {
  description = "IAM path every workload role must use, or CI is not allowed to create it"
  value       = local.workload_role_path
}
