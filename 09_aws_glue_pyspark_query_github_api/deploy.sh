#!/usr/bin/env bash
# Upload the PySpark script to S3 and deploy/update the Glue CloudFormation stack.
#
# Usage:
#   bash deploy.sh            # upload script + deploy stack
#
# Optional env vars (override defaults):
#   AWS_PROFILE    deploying profile (default: local — admin rights)
#   AWS_REGION     (default: us-east-1)
#   BUCKET_PREFIX  (default: surfalytics-raw-csv)
#   SCRIPT_S3_KEY  (default: glue-scripts/extract_github_data_spark.py)
#   AWS_ACCOUNT    (auto-detected via STS if not set)
set -euo pipefail

PROFILE="${AWS_PROFILE:-local}"
REGION="${AWS_REGION:-us-east-1}"
BUCKET_PREFIX="${BUCKET_PREFIX:-surfalytics-raw-csv}"
SCRIPT_S3_KEY="${SCRIPT_S3_KEY:-glue-scripts/extract_github_data_spark.py}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_SCRIPT="${SCRIPT_DIR}/src/extract_github_data_spark.py"

export AWS_REGION="$REGION"

# ── Step 1: Resolve AWS account ID + bucket name ──────────────────────────────
echo ">>> Resolving AWS account ID..."
ACCOUNT_ID="${AWS_ACCOUNT:-}"
if [[ -z "$ACCOUNT_ID" ]]; then
  ACCOUNT_ID=$(aws sts get-caller-identity --profile "$PROFILE" --query 'Account' --output text)
fi
BUCKET="${BUCKET_PREFIX}-${ACCOUNT_ID}"
echo "    Account: $ACCOUNT_ID"
echo "    Bucket:  $BUCKET"

# ── Step 2: Upload the PySpark script to S3 ───────────────────────────────────
echo ">>> Uploading PySpark script to s3://${BUCKET}/${SCRIPT_S3_KEY} ..."
aws s3 cp "$LOCAL_SCRIPT" "s3://${BUCKET}/${SCRIPT_S3_KEY}" \
  --profile "$PROFILE" --region "$REGION"

# ── Step 3: Deploy/update the Glue stack ──────────────────────────────────────
echo ">>> Deploying Glue CloudFormation stack (surfalytics-glue)..."
AWS_PROFILE="$PROFILE" AWS_REGION="$REGION" \
  bash "${SCRIPT_DIR}/../infrastructure/scripts/deploy-stack.sh" glue

echo ""
echo "Done."
echo "  Script:    s3://${BUCKET}/${SCRIPT_S3_KEY}"
echo "  Glue job:  surfalytics-github-ingest-glue"
echo ""
echo "Run a job:"
echo "  bash submit_job.sh --target-rows 100 --wait"
