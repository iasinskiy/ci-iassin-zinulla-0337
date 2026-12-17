#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  gitleaks)
    tool=gitleaks
    url=https://github.com/gitleaks/gitleaks/releases/download/v8.30.0/gitleaks_8.30.0_linux_x64.tar.gz
    checksum=79a3ab579b53f71efd634f3aaf7e04a0fa0cf206b7ed434638d1547a2470a66e
    ;;
  trivy)
    tool=trivy
    url=https://github.com/aquasecurity/trivy/releases/download/v0.77.0/trivy_0.77.0_Linux-64bit.tar.gz
    checksum=c9504e6ff8184b91e8e7266c84ad8538f76347f1e5488e07cb083855883cd9a6
    ;;
  *)
    echo "Usage: bash scripts/install-ci-scanner.sh {gitleaks|trivy}" >&2
    exit 2
    ;;
esac

directory=$(mktemp -d)
curl -fsSL --retry 3 -o "$directory/download.tar.gz" "$url"
echo "$checksum  $directory/download.tar.gz" | sha256sum --check
tar -xzf "$directory/download.tar.gz" -C "$directory" "$tool"
echo "$directory" >> "$GITHUB_PATH"
