output "user_pool_id" {
  value = aws_cognito_user_pool.main.id
}
output "client_id" {
  value = aws_cognito_user_pool_client.portal.id
}
output "api_url" {
  value = aws_apigatewayv2_api.lifecycle.api_endpoint
}
output "onboard_state_machine_arn" {
  value = aws_sfn_state_machine.onboard.arn
}
output "offboard_state_machine_arn" {
  value = aws_sfn_state_machine.offboard.arn
}
