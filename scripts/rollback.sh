#!/usr/bin/env bash
# Deploy an existing ECR SHA through SSM. The CI workflow uses the same path.
set -euo pipefail

tag=${1:-}
if [[ $# -ne 1 || ! "$tag" =~ ^[0-9a-f]{40}$ ]]; then
  echo "Usage: bash scripts/rollback.sh <full lowercase Git SHA in ECR>" >&2
  exit 2
fi

: "${ECR_REPOSITORY_URL:?Set ECR_REPOSITORY_URL from Terraform output ecr_repository_url}"
: "${K3S_SERVER_INSTANCE_ID:?Set K3S_SERVER_INSTANCE_ID from Terraform output k3s_server_instance_id}"
: "${ALB_URL:?Set ALB_URL from Terraform output alb_url}"
if [[ ! "$ECR_REPOSITORY_URL" =~ ^[0-9]{12}\.dkr\.ecr\.eu-central-1\.amazonaws\.com/ci-iassin-zinulla-0337-app$ ||
      ! "$K3S_SERVER_INSTANCE_ID" =~ ^i-[0-9a-f]{17}$ ||
      ! "$ALB_URL" =~ ^https://[a-zA-Z0-9.-]+/?$ ]]; then
  echo "Check the ECR URL, k3s server instance ID and HTTPS ALB URL against Terraform outputs." >&2
  exit 2
fi

export AWS_PAGER=""
region=eu-central-1
image="$ECR_REPOSITORY_URL:$tag"
alb_url=${ALB_URL%/}

aws ecr describe-images --region "$region" --repository-name "${ECR_REPOSITORY_URL#*/}" \
  --image-ids "imageTag=$tag" --query 'imageDetails[0].imageDigest' --output text

# A strategic merge preserves other containers and env vars, with one rollout revision.
patch=$(jq -cn --arg image "$image" --arg tag "$tag" '{
  spec: {template: {spec: {
    initContainers: [{name: "prepare-secrets", image: $image}],
    containers: [{name: "app", image: $image, env: [
      {name: "APP_VERSION", value: $tag},
      {name: "GIT_SHA", value: $tag}
    ]}]
  }}}
}')
commands=$(cat <<EOF
set -eu
k3s kubectl -n bike-sharing patch deployment/bike-sharing --type=strategic -p '$patch'
k3s kubectl -n bike-sharing rollout status deployment/bike-sharing --timeout=180s
k3s kubectl -n bike-sharing get pods -l app=bike-sharing -o wide
k3s kubectl -n bike-sharing get pods -l app=bike-sharing -o 'custom-columns=NAME:.metadata.name,INIT_IMAGE:.spec.initContainers[*].image,APP_IMAGE:.spec.containers[*].image'
EOF
)
parameters=$(jq -cn --arg commands "$commands" '{commands: [$commands], executionTimeout: ["240"]}')
command_id=$(aws ssm send-command --region "$region" \
  --document-name AWS-RunShellScript --instance-ids "$K3S_SERVER_INSTANCE_ID" \
  --comment "Roll out bike-sharing $tag" --timeout-seconds 90 \
  --parameters "$parameters" --query 'Command.CommandId' --output text)
echo "SSM command $command_id"

deadline=$((SECONDS + 360))
status=Pending
while (( SECONDS < deadline )); do
  if invocation=$(aws ssm get-command-invocation --region "$region" \
    --command-id "$command_id" --instance-id "$K3S_SERVER_INSTANCE_ID" --output json 2>&1); then
    status=$(jq -er '.Status' <<< "$invocation")
    case "$status" in
      Pending|InProgress|Delayed|Cancelling) ;;
      *)
        jq -r '.StandardOutputContent // empty' <<< "$invocation"
        jq -r '.StandardErrorContent // empty' <<< "$invocation" >&2
        echo "SSM status: $status"
        break
        ;;
    esac
  elif [[ "$invocation" != *'(InvocationDoesNotExist)'* ]]; then
    printf '%s\n' "$invocation" >&2
    exit 1
  fi
  sleep 5
done
if [[ "$status" != Success ]]; then
  echo "Rollout failed or timed out (last SSM status: $status)." >&2
  exit 1
fi

# The M4 ALB uses a self-signed certificate. Allow time for target health and draining.
deadline=$((SECONDS + 120))
while (( SECONDS < deadline )); do
  if health=$(curl -kfSs --max-time 8 "$alb_url/healthz") &&
     jq -e '.status == "ok"' <<< "$health" >/dev/null &&
     ready=$(curl -kfSs --max-time 8 "$alb_url/readyz") &&
     jq -e '.ready == true' <<< "$ready" >/dev/null &&
     info=$(curl -kfSs --max-time 8 "$alb_url/info") &&
     jq -e --arg tag "$tag" '.version == $tag and .git_sha == $tag' <<< "$info" >/dev/null; then
    jq -c . <<< "$health"
    jq -c . <<< "$ready"
    jq -c '{version, git_sha}' <<< "$info"
    exit 0
  fi
  sleep 5
done

echo "ALB smoke checks failed for $tag. Last /info response: ${info:-unavailable}" >&2
exit 1
