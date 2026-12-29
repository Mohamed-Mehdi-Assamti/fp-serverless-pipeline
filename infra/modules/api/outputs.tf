output "url" {
  description = "Base URL of the HTTP API."
  value       = aws_apigatewayv2_api.api.api_endpoint
}

output "id" {
  value = aws_apigatewayv2_api.api.id
}
