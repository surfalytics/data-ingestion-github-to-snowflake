#!/usr/bin/env bash
# Deploy the dbt CloudFormation stack (ECR repo + ECS task def), then build the
# dbt-core image and push it to ECR.
#
# Usage:
#   bash deploy.sh                 # deploy stack + build + push
#   bash deploy.sh --skip-stack    # build + push only (stack already exists)
#
# Optional env vars (override defaults):
#   AWS_PROFILE   deploying profile (default: local — admin rights)
#   AWS_REGION    ECR/ECS region    (default: us-east-1 — with the rest of the repo)
#   ECR_REPO      ECR repo name      (default: surfalytics-dbt-athena)
#   AWS_ACCOUNT   (auto-detected via STS if not set)
#
# NOTE: the image runs against Athena/Glue/S3 in us-west-2 (the data lake region),
# controlled by DBT_AWS_REGION in the task def / run_dbt_local.sh — not this region.
set -euo pipefail

PROFILE="${AWS_PROFILE:-local}"
REGION="${AWS_REGION:-us-east-1}"
ECR_REPO="${ECR_REPO:-surfalytics-dbt-athena}"
SKIP_STACK="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-stack) SKIP_STACK="true"; shift ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export AWS_REGION="$REGION"

# ── Step 1: Resolve AWS account ID ────────────────────────────────────────────
echo ">>> Resolving AWS account ID..."
ACCOUNT_ID="${AWS_ACCOUNT:-}"
if [[ -z "$ACCOUNT_ID" ]]; then
  ACCOUNT_ID=$(aws sts get-caller-identity --profile "$PROFILE" --query 'Account' --output text)
fi
ECR_REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"
FULL_IMAGE="${ECR_REGISTRY}/${ECR_REPO}:latest"
echo "    Account: $ACCOUNT_ID"
echo "    Image:   $FULL_IMAGE"

# ── Step 2: Deploy the dbt CF stack (creates the ECR repo + task def) ──────────
if [[ "$SKIP_STACK" == "true" ]]; then
  echo ">>> Skipping CloudFormation deploy (--skip-stack)."
else
  echo ">>> Deploying dbt CloudFormation stack (surfalytics-dbt)..."
  AWS_PROFILE="$PROFILE" AWS_REGION="$REGION" \
    bash "${SCRIPT_DIR}/../infrastructure/scripts/deploy-stack.sh" dbt
fi

# ── Step 3: Build the image (linux/amd64 for Fargate) ─────────────────────────
echo ">>> Building Docker image (linux/amd64)..."
docker build --platform linux/amd64 -t "${ECR_REPO}:latest" "$SCRIPT_DIR"

# ── Step 4: Authenticate to ECR ───────────────────────────────────────────────
echo ">>> Authenticating to ECR ($REGION)..."
aws ecr get-login-password --profile "$PROFILE" --region "$REGION" \
  | docker login --username AWS --password-stdin "$ECR_REGISTRY"

# ── Step 5: Tag + push ────────────────────────────────────────────────────────
echo ">>> Pushing $FULL_IMAGE ..."
docker tag "${ECR_REPO}:latest" "$FULL_IMAGE"
docker push "$FULL_IMAGE"

echo ""
echo "Done."
echo "  ECR image:       $FULL_IMAGE"
echo "  ECS task def:    surfalytics-dbt-athena-task"
echo ""
echo "Run dbt locally against us-west-2:"
echo "  bash run_dbt_local.sh                 # dbt build"
echo "  bash run_dbt_local.sh run --select fct_messages"
