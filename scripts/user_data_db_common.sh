#!/bin/bash
# Shared by the database launch templates. Secret values stay in files or pipes.
export DEBIAN_FRONTEND=noninteractive AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=10 AWS_PAGER=
assets=/opt/project-bootstrap

install_base_packages() {
    # The database security groups permit outbound HTTPS.
    sed -i -E '/^URIs:/s@http://@https://@g' /etc/apt/sources.list.d/ubuntu.sources
    apt-get -o Acquire::Retries=5 update
    apt-get -y --no-install-recommends install ca-certificates curl unzip
    if ! command -v aws >/dev/null; then
        local scratch
        scratch=$(mktemp -d)
        curl --fail --silent --show-error --retry 8 \
            https://awscli.amazonaws.com/awscli-exe-linux-aarch64.zip -o "$scratch/aws.zip"
        unzip -q "$scratch/aws.zip" -d "$scratch"
        "$scratch/aws/install"
        rm -rf "$scratch"
    fi
}

read_secret() {
    aws secretsmanager get-secret-value --secret-id "$1" --query SecretString --output text
}

assert_ssm_running() {
    systemctl enable --now snap.amazon-ssm-agent.amazon-ssm-agent.service
}
