#!/usr/bin/env bash
# Upload the Glue Python Shell script to S3 so the surfalytics-github-ingest-glue-pyshell
# job can read it at run time.
#
# The Glue job + role themselves are created once by the admin (local) profile via:
#   bash infrastructure/scripts/deploy-stack.sh glue-pyshell
# This script (run with the restricted surfalytics-lab profile) just (re)uploads the
# script after each edit. Glue reads the script from S3 on every run.
#
# Usage:
#   bash deploy.sh
#
# Optional env vars (override defaults):
#   AWS_REGION       (default: us-east-1)
#   S3_BUCKET        (default: surfalytics-raw-csv-<account-id>)
#   SCRIPT_S3_PREFIX (default: glue-scripts)
#   AWS_ACCOUNT      (auto-detected via STS if not set)
set -euo pipefail

PROFILE="surfalytics-lab"
REGION="${AWS_REGION:-us-east-1}"
SCRIPT_S3_PREFIX="${SCRIPT_S3_PREFIX:-glue-scripts}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_SCRIPT="${SCRIPT_DIR}/src/extract_github_data.py"

export AWS_REGION="$REGION"

# ── Step 1: Resolve AWS account ID + bucket ────────────────────────────────────
echo ">>> Resolving AWS account ID..."
ACCOUNT_ID="${AWS_ACCOUNT:-}"
if [[ -z "$ACCOUNT_ID" ]]; then
  ACCOUNT_ID=$(aws sts get-caller-identity --profile "$PROFILE" --query 'Account' --output text)
fi
echo "    Account: $ACCOUNT_ID"

S3_BUCKET="${S3_BUCKET:-surfalytics-raw-csv-${ACCOUNT_ID}}"
S3_URI="s3://${S3_BUCKET}/${SCRIPT_S3_PREFIX}/extract_github_data.py"

# ── Step 2: Upload the script ──────────────────────────────────────────────────
echo ">>> Uploading $LOCAL_SCRIPT"
echo "    to $S3_URI ..."
aws s3 cp "$LOCAL_SCRIPT" "$S3_URI" \
  --profile "$PROFILE" \
  --region "$REGION"

echo ""
echo "Done. Script uploaded to $S3_URI"
echo ""
echo "Run the job:"
echo "  bash submit_job.sh"
echo "  bash submit_job.sh --target-rows 100 --wait"
