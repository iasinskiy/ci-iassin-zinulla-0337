# App node bootstrap, called by Terraform after it supplies the node settings.
export DEBIAN_FRONTEND=noninteractive AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=10 AWS_PAGER=
systemctl enable --now snap.amazon-ssm-agent.amazon-ssm-agent.service
systemctl disable --now ssh.socket ssh.service || true

sed -i -E '/^URIs:/s@http://@https://@g' /etc/apt/sources.list.d/ubuntu.sources
apt-get -o Acquire::Retries=5 update
apt-get -y --no-install-recommends install ca-certificates curl unzip
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

if ! command -v aws >/dev/null; then
    curl -fsSL --retry 8 https://awscli.amazonaws.com/awscli-exe-linux-aarch64.zip -o "$scratch/aws.zip"
    unzip -q "$scratch/aws.zip" -d "$scratch"
    "$scratch/aws/install"
fi

bash /opt/bike-sharing/install-app-log-shipper.sh "$AWS_DEFAULT_REGION" "$APP_LOG_GROUP"

install -d -m 0700 /etc/rancher/k3s
install -d -m 0755 /var/lib/rancher/credentialprovider/bin
aws secretsmanager get-secret-value --secret-id "$PLATFORM_SECRET_ARN" --query SecretString --output text |
    python3 -c '
import json
import os
import sys
from pathlib import Path
from urllib.parse import quote

secret = json.load(sys.stdin)
Path("/etc/rancher/k3s/join-token").write_text(secret["K3S_TOKEN"] + "\n")
if os.environ["NODE_ROLE"] == "server":
    output = Path(sys.argv[1])
    user = quote(secret["CLICKHOUSE_USER"], safe="")
    password = quote(secret["CLICKHOUSE_PASSWORD"], safe="")
    host = os.environ["CLICKHOUSE_IP"]
    for name, value in {
        "secret-key": secret["SECRET_KEY"],
        "db-password": secret["DB_PASSWORD"],
        "clickhouse-url": f"clickhouse://{user}:{password}@{host}:8123/bike_sharing",
    }.items():
        path = output / name
        path.write_text(value)
        path.chmod(0o400)
' "$scratch"
chmod 0400 /etc/rancher/k3s/join-token

helper=ecr-credential-provider-linux-arm64
helper_url="https://storage.googleapis.com/k8s-artifacts-prod/binaries/cloud-provider-aws/v1.34.4/linux/arm64/$helper"
curl -fsSL --retry 8 "$helper_url" -o "$scratch/$helper"
hash=6fefc925d55fb0f97a5bb3300e6754b844f99178b424f5cf025b9e405aced242
printf '%s  %s\n' "$hash" "$scratch/$helper" | sha256sum -c -
install -m 0755 "$scratch/$helper" /var/lib/rancher/credentialprovider/bin/ecr-credential-provider

cat > /var/lib/rancher/credentialprovider/config.yaml <<EOF
apiVersion: kubelet.config.k8s.io/v1
kind: CredentialProviderConfig
providers:
  - name: ecr-credential-provider
    apiVersion: credentialprovider.kubelet.k8s.io/v1
    matchImages:
      - "$ECR_REGISTRY"
    defaultCacheDuration: 10h
EOF
cat > /etc/rancher/k3s/config.yaml <<'EOF'
token-file: /etc/rancher/k3s/join-token
image-credential-provider-bin-dir: /var/lib/rancher/credentialprovider/bin
image-credential-provider-config: /var/lib/rancher/credentialprovider/config.yaml
EOF

if [[ "$NODE_ROLE" == server ]]; then
    cat >> /etc/rancher/k3s/config.yaml <<EOF
tls-san: ["$SERVER_IP"]
secrets-encryption: true
disable: [servicelb]
EOF
else
    cat >> /etc/rancher/k3s/config.yaml <<EOF
server: https://$SERVER_IP:6443
node-label: ["bike-sharing/worker=true"]
EOF
fi

curl -fsSL --retry 8 https://get.k3s.io -o "$scratch/install-k3s.sh"
INSTALL_K3S_VERSION="$K3S_VERSION" INSTALL_K3S_EXEC="$NODE_ROLE" sh "$scratch/install-k3s.sh"

if [[ "$NODE_ROLE" == server ]]; then
    timeout 300 bash -c 'until k3s kubectl get --raw=/readyz >/dev/null 2>&1; do sleep 3; done'
    k3s kubectl apply -f /opt/bike-sharing/namespace.yaml
    k3s kubectl -n bike-sharing create secret generic platform \
        --from-file="secret-key=$scratch/secret-key" \
        --from-file="db-password=$scratch/db-password" \
        --from-file="clickhouse-url=$scratch/clickhouse-url" \
        --dry-run=client -o yaml | k3s kubectl apply --server-side -f -
    k3s kubectl apply -f /opt/bike-sharing/network-policy.yaml
    k3s kubectl apply -f /opt/bike-sharing/app.yaml
fi
