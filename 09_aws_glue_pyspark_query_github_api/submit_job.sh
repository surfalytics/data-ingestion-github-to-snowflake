#!/usr/bin/env bash
# Start a GitHub ingestion Glue job run.
#
# Usage:
#   bash submit_job.sh
#   bash submit_job.sh --target-rows 100
#   bash submit_job.sh --target-rows 100 --wait
#
# Flags:
#   --target-rows N   Number of repos to collect (default: 1000)
#   --wait            Poll until the run reaches a terminal state and print it
#
# Optional env vars:
#   AWS_PROFILE   profile that starts the run (default: surfalytics-lab)
#   AWS_REGION    (default: us-east-1)
set -euo pipefail

PROFILE="${AWS_PROFILE:-surfalytics-lab}"
REGION="${AWS_REGION:-us-east-1}"
JOB_NAME="surfalytics-github-ingest-glue"
TARGET_ROWS="1000"
WAIT_FOR_COMPLETION="false"

# ── Parse flags ───────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --target-rows) TARGET_ROWS="$2";           shift 2 ;;
    --wait)        WAIT_FOR_COMPLETION="true";  shift   ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

export AWS_REGION="$REGION"

echo ">>> Starting Glue job run: $JOB_NAME"
echo "    Target rows: $TARGET_ROWS"

RUN_ID=$(aws glue start-job-run \
  --profile "$PROFILE" \
  --region "$REGION" \
  --job-name "$JOB_NAME" \
  --arguments "{\"--TARGET_ROWS\":\"$TARGET_ROWS\"}" \
  --query 'JobRunId' --output text)

echo ""
echo "Job run started: $RUN_ID"
echo ""
echo "Monitor status:"
echo "  aws glue get-job-run --job-name $JOB_NAME --run-id $RUN_ID --profile $PROFILE --query 'JobRun.JobRunState'"
echo ""
echo "Stream logs:"
echo "  aws logs tail /aws-glue/jobs/output --follow --profile $PROFILE"
echo "  aws logs tail /aws-glue/jobs/error  --follow --profile $PROFILE"

# ── Optional wait ─────────────────────────────────────────────────────────────
if [[ "$WAIT_FOR_COMPLETION" == "true" ]]; then
  echo ""
  echo ">>> Waiting for run $RUN_ID to complete..."
  while true; do
    STATE=$(aws glue get-job-run \
      --profile "$PROFILE" \
      --region "$REGION" \
      --job-name "$JOB_NAME" \
      --run-id "$RUN_ID" \
      --query 'JobRun.JobRunState' --output text)
    echo "    State: $STATE"
    case "$STATE" in
      SUCCEEDED)                  echo "Job run succeeded."; break ;;
      FAILED|ERROR|TIMEOUT|STOPPED) echo "Job run $STATE. Check logs above."; exit 1 ;;
      *)                          sleep 15 ;;
    esac
  done
fi
