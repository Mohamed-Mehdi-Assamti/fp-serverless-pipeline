output "api_url" {
  description = "Base URL of the upload API."
  value       = module.api.url
}

output "upload_bucket" {
  value = module.storage.bucket_name
}
