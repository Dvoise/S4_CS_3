# The server publishes its kubeconfig to SSM so you can run kubectl from your laptop through an SSM port-forward.
data "aws_caller_identity" "current" {}

resource "aws_iam_role_policy" "node_write_kubeconfig" {
  name = "write-k3s-kubeconfig"
  role = aws_iam_role.node.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ssm:PutParameter"]
      Resource = "arn:aws:ssm:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:parameter/${var.name_prefix}/k3s/kubeconfig"
    }]
  })
}
