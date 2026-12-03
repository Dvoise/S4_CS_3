data "aws_region" "current" {}

# ---------------------------------------------------------------- identity (Cognito)
resource "aws_cognito_user_pool" "main" {
  name                     = "${var.name_prefix}-employees"
  auto_verified_attributes = ["email"]

  username_configuration {
    case_sensitive = false
  }
  admin_create_user_config {
    allow_admin_create_user_only = true # no self sign-up, only the onboarding workflow creates accounts
  }
  password_policy {
    minimum_length    = 10
    require_lowercase = true
    require_uppercase = true
    require_numbers   = true
    require_symbols   = true
  }
  schema {
    name                = "department"
    attribute_data_type = "String"
    mutable             = true
    string_attribute_constraints {
      max_length = "80"
    }
  }
  schema {
    name                = "role"
    attribute_data_type = "String"
    mutable             = true
    string_attribute_constraints {
      max_length = "40"
    }
  }
}

resource "aws_cognito_user_group" "roles" {
  for_each     = toset(["Role1_Developer", "Role2_Finance", "HR_Admin"])
  name         = each.key
  user_pool_id = aws_cognito_user_pool.main.id
}

resource "aws_cognito_user_pool_client" "portal" {
  name                          = "${var.name_prefix}-portal"
  user_pool_id                  = aws_cognito_user_pool.main.id
  explicit_auth_flows           = ["ALLOW_USER_PASSWORD_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors = "ENABLED"
}

# ---------------------------------------------------------------- Lambdas
# Run once before apply:  pip install pymysql -t Terraform/modules/lifecycle/lambda
data "archive_file" "lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda"
  output_path = "${path.module}/lifecycle.zip"
}

resource "aws_iam_role" "lambda" {
  name = "${var.name_prefix}-lifecycle-lambda-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_vpc" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "lambda" {
  name = "lifecycle-actions"
  role = aws_iam_role.lambda.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["cognito-idp:AdminCreateUser", "cognito-idp:AdminGetUser", "cognito-idp:AdminAddUserToGroup",
          "cognito-idp:AdminDisableUser", "cognito-idp:AdminUserGlobalSignOut", "cognito-idp:AdminDeleteUser"]
        Resource = aws_cognito_user_pool.main.arn
      },
      {
        Effect   = "Allow"
        Action   = ["states:StartExecution"]
        Resource = [aws_sfn_state_machine.onboard.arn, aws_sfn_state_machine.offboard.arn]
      }
    ]
  })
}

locals {
  db_env = {
    DB_HOST             = var.db_host
    DB_USER             = var.db_user
    DB_PASSWORD         = var.db_password
    DB_NAME             = var.db_name
    COGNITO_USER_POOL_ID = aws_cognito_user_pool.main.id
    DEMO_TEMP_PASSWORD  = var.demo_temp_password
  }
}

resource "aws_lambda_function" "task" {
  for_each         = { onboard = "onboard_handler", workspace = "workspace_handler", offboard = "offboard_handler" }
  function_name    = "${var.name_prefix}-${each.key}"
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "lifecycle.${each.value}"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = 30

  vpc_config {
    subnet_ids         = var.private_subnet_ids
    security_group_ids = [var.lambda_sg_id]
  }
  environment {
    variables = local.db_env
  }
}

resource "aws_lambda_function" "api" {
  function_name    = "${var.name_prefix}-lifecycle-api"
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "lifecycle.api_handler"
  filename         = data.archive_file.lambda.output_path
  source_code_hash = data.archive_file.lambda.output_base64sha256
  timeout          = 10

  environment {
    variables = {
      ONBOARD_ARN  = aws_sfn_state_machine.onboard.arn
      OFFBOARD_ARN = aws_sfn_state_machine.offboard.arn
    }
  }
}

# ---------------------------------------------------------------- Step Functions (your existing ASL files)
resource "aws_iam_role" "sfn" {
  name = "${var.name_prefix}-lifecycle-sfn-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "states.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "sfn" {
  name = "invoke-lifecycle-lambdas"
  role = aws_iam_role.sfn.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["lambda:InvokeFunction"], Resource = [for f in aws_lambda_function.task : f.arn] }]
  })
}

resource "aws_sfn_state_machine" "onboard" {
  name     = "${var.name_prefix}-onboarding"
  role_arn = aws_iam_role.sfn.arn
  definition = templatefile("${path.module}/../../../step_functions/onboard_workflow.asl.json", {
    OnboardLambdaArn   = aws_lambda_function.task["onboard"].arn
    WorkspaceLambdaArn = aws_lambda_function.task["workspace"].arn
  })
}

resource "aws_sfn_state_machine" "offboard" {
  name     = "${var.name_prefix}-offboarding"
  role_arn = aws_iam_role.sfn.arn
  definition = templatefile("${path.module}/../../../step_functions/offboard_workflow.asl.json", {
    OffboardLambdaArn = aws_lambda_function.task["offboard"].arn
  })
}

# ---------------------------------------------------------------- API in front of the workflows (JWT-checked by API Gateway)
resource "aws_apigatewayv2_api" "lifecycle" {
  name          = "${var.name_prefix}-lifecycle-api"
  protocol_type = "HTTP"
}

resource "aws_apigatewayv2_authorizer" "cognito" {
  api_id           = aws_apigatewayv2_api.lifecycle.id
  name             = "cognito-jwt"
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  jwt_configuration {
    issuer   = "https://cognito-idp.${data.aws_region.current.name}.amazonaws.com/${aws_cognito_user_pool.main.id}"
    audience = [aws_cognito_user_pool_client.portal.id]
  }
}

resource "aws_apigatewayv2_integration" "api" {
  api_id                 = aws_apigatewayv2_api.lifecycle.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "post" {
  for_each           = toset(["onboard", "offboard"])
  api_id             = aws_apigatewayv2_api.lifecycle.id
  route_key          = "POST /${each.key}"
  target             = "integrations/${aws_apigatewayv2_integration.api.id}"
  authorization_type = "JWT"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.lifecycle.id
  name        = "$default"
  auto_deploy = true
}

resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.lifecycle.execution_arn}/*/*"
}
