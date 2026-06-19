#!/usr/bin/env bash
# Upload the Week 10 DAGs + requirements.txt to the MWAA DAGs bucket.
#
# MWAA auto-syncs the bucket, so re-running this is how you (re)deploy DAG changes.
# The bucket name is read from the surfalytics-mwaa stack output DagsBucketName.
#
# Usage:
#   bash infrastructure/scripts/upload-mwaa-dags.sh
#
# Optional env vars:
#   AWS_PROFILE   deploying profile (default: local)
#   AWS_REGION    region            (default: us-east-1)
#   MWAA_STACK_NAME  CF stack to read the bucket from (default: surfalytics-mwaa)
#   DAGS_BUCKET   override the destination bucket (skips the stack lookup)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEEK_DIR="${SCRIPT_DIR}/../../10_aws_managed_airflow"
PROFILE="${AWS_PROFILE:-local}"
REGION="${AWS_REGION:-us-east-1}"
STACK_NAME="${MWAA_STACK_NAME:-surfalytics-mwaa}"

BUCKET="${DAGS_BUCKET:-}"
if [[ -z "${BUCKET}" ]]; then
  BUCKET=$(aws cloudformation describe-stacks \
    --profile "$PROFILE" --region "$REGION" \
    --stack-name "$STACK_NAME" \
    --query "Stacks[0].Outputs[?OutputKey=='DagsBucketName'].OutputValue" \
    --output text)
fi

if [[ -z "${BUCKET}" || "${BUCKET}" == "None" ]]; then
  echo "Could not resolve the DAGs bucket. Is the '${STACK_NAME}' stack deployed?" >&2
  echo "Set DAGS_BUCKET explicitly to override." >&2
  exit 1
fi

echo "Profile: $PROFILE  Region: $REGION  Bucket: $BUCKET"
echo ""

# Sync the dags/ folder (delete removes DAGs that were deleted locally).
echo "Syncing dags/ -> s3://${BUCKET}/dags/"
aws s3 sync "${WEEK_DIR}/dags/" "s3://${BUCKET}/dags/" \
  --profile "$PROFILE" --region "$REGION" \
  --delete --exclude "__pycache__/*"

# Upload requirements.txt to the bucket root.
echo "Uploading requirements.txt -> s3://${BUCKET}/requirements.txt"
aws s3 cp "${WEEK_DIR}/requirements.txt" "s3://${BUCKET}/requirements.txt" \
  --profile "$PROFILE" --region "$REGION"

echo ""
echo "Done. MWAA will pick up the changes within a minute or two."
echo "If requirements.txt changed, update the environment's Requirements file"
echo "version in the MWAA console (or via update-environment) to trigger a reinstall."
