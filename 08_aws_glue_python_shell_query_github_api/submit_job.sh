#!/usr/bin/env bash
# Start a GitHub ingestion Glue Python Shell job run.
#
# Usage:
#   bash submit_job.sh
#   bash submit_job.sh --target-rows 100
#   bash submit_job.sh --target-rows 100 --wait
#
# Flags:
#   --target-rows N   Number of repos to collect (default: job default of 1000)
#   --dry-run         Pass --dry-run to the script (writes the CSV inside the Glue
#                     container instead of S3 — a smoke test that the job starts)
#   --job-name NAME   Glue job name (default: surfalytics-github-ingest-glue-pyshell)
#   --wait            Poll until the run reaches a terminal state and print it
set -euo pipefail

PROFILE="surfalytics-lab"
REGION="${AWS_REGION:-us-east-1}"
JOB_NAME="surfalytics-github-ingest-glue-pyshell"
TARGET_ROWS=""
DRY_RUN=""
WAIT_FOR_COMPLETION="false"

# ── Parse flags ─────────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --target-rows) TARGET_ROWS="$2";           shift 2 ;;
    --dry-run)     DRY_RUN="true";             shift   ;;
    --job-name)    JOB_NAME="$2";              shift 2 ;;
    --wait)        WAIT_FOR_COMPLETION="true"; shift   ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

export AWS_REGION="$REGION"

# Build the --arguments JSON map only from flags the caller passed; anything
# omitted falls back to the job's DefaultArguments (set in the CloudFormation stack).
PAIRS=()
if [[ -n "$TARGET_ROWS" ]]; then
  PAIRS+=("\"--target-rows\":\"$TARGET_ROWS\"")
fi
if [[ -n "$DRY_RUN" ]]; then
  # --dry-run is a store_true flag; Glue passes it through to argparse as a value-less arg.
  PAIRS+=("\"--dry-run\":\"\"")
fi
ARGS_JSON="{}"
if [[ ${#PAIRS[@]} -gt 0 ]]; then
  ARGS_JSON="{$(IFS=,; echo "${PAIRS[*]}")}"
fi

echo ">>> Starting Glue job run: $JOB_NAME"
echo "    Region:    $REGION"
echo "    Arguments: $ARGS_JSON"

if [[ "$ARGS_JSON" == "{}" ]]; then
  RUN_ID=$(aws glue start-job-run \
    --profile "$PROFILE" --region "$REGION" \
    --job-name "$JOB_NAME" \
    --query 'JobRunId' --output text)
else
  RUN_ID=$(aws glue start-job-run \
    --profile "$PROFILE" --region "$REGION" \
    --job-name "$JOB_NAME" \
    --arguments "$ARGS_JSON" \
    --query 'JobRunId' --output text)
fi

echo ""
echo "Run started: $RUN_ID"
echo ""
echo "Check status:"
echo "  aws glue get-job-run --job-name $JOB_NAME --run-id $RUN_ID --profile $PROFILE --query 'JobRun.JobRunState'"
echo ""
echo "Stream logs:"
echo "  aws logs tail /aws-glue/python-jobs/output --follow --profile $PROFILE"
echo "  aws logs tail /aws-glue/python-jobs/error  --follow --profile $PROFILE"

# ── Optional wait ─────────────────────────────────────────────────────────────────
if [[ "$WAIT_FOR_COMPLETION" == "true" ]]; then
  echo ""
  echo ">>> Waiting for run $RUN_ID to complete..."
  while true; do
    STATE=$(aws glue get-job-run \
      --profile "$PROFILE" --region "$REGION" \
      --job-name "$JOB_NAME" --run-id "$RUN_ID" \
      --query 'JobRun.JobRunState' --output text)
    echo "    State: $STATE"
    case "$STATE" in
      SUCCEEDED)                  echo "Run succeeded."; break ;;
      FAILED|TIMEOUT|STOPPED|ERROR) echo "Run $STATE. Check logs above."; exit 1 ;;
      *)                          sleep 15 ;;
    esac
  done
fi
