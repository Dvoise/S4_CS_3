#!/bin/bash
set -euxo pipefail
exec > >(tee /var/log/k3s-bootstrap.log) 2>&1
export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get install -y curl unzip prometheus-node-exporter
curl -sSL https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o /tmp/awscli.zip
unzip -q /tmp/awscli.zip -d /tmp && /tmp/aws/install

TOKEN=$(aws ssm get-parameter --region ${region} --name ${token_param} --with-decryption --query Parameter.Value --output text)

# The agent service keeps retrying until the server is up
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${k3s_version}" K3S_URL="https://${server_ip}:6443" K3S_TOKEN="$TOKEN" \
  INSTALL_K3S_EXEC="agent --node-label pool=${pool}" sh -
