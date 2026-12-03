#!/bin/bash
set -euxo pipefail
exec > >(tee /var/log/k3s-bootstrap.log) 2>&1
export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get install -y curl unzip prometheus-node-exporter
curl -sSL https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o /tmp/awscli.zip
unzip -q /tmp/awscli.zip -d /tmp && /tmp/aws/install

TOKEN=$(aws ssm get-parameter --region ${region} --name ${token_param} --with-decryption --query Parameter.Value --output text)

# Traefik and the service load balancer are not needed: the ALB talks to the portal Service on NodePort 30080
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${k3s_version}" K3S_TOKEN="$TOKEN" \
  INSTALL_K3S_EXEC="server --disable traefik --disable servicelb --write-kubeconfig-mode 644 --node-label pool=control" sh -

until k3s kubectl get nodes >/dev/null 2>&1; do sleep 5; done

# Publish the kubeconfig (SSM parameter next to the token: .../k3s/kubeconfig)
aws ssm put-parameter --region ${region} --name "$(dirname ${token_param})/kubeconfig" \
  --type SecureString --overwrite --value file:///etc/rancher/k3s/k3s.yaml
