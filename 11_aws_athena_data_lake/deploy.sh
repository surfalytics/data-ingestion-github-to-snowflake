#!/usr/bin/env bash
# Materialize the NDJSON copy of the Discord data lake, then deploy/update the
# Athena CloudFormation stack (Glue database + table + workgroup).
#
# Usage:
#   bash deploy.sh                 # convert existing data + deploy stack
#   bash deploy.sh --skip-convert  # deploy stack only (data already NDJSON)
#
# Optional env vars (override defaults):
#   AWS_PROFILE       deploying profile (default: local — admin rights)
#   AWS_REGION        (default: us-west-2 — where the data-lake bucket lives)
#   DATA_LAKE_BUCKET  (default: surfalytics-data-lake-raw)
#
# NOTE: the surfalytics-data-lake-raw bucket is in us-west-2, so Athena + the Glue
# catalog must live in us-west-2 too (Athena requires the results bucket to be in
# the query region) — hence the us-west-2 default here, unlike the rest of the repo.
set -euo pipefail

PROFILE="${AWS_PROFILE:-local}"
REGION="${AWS_REGION:-us-west-2}"
DATA_LAKE_BUCKET="${DATA_LAKE_BUCKET:-surfalytics-data-lake-raw}"
SKIP_CONVERT="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-convert) SKIP_CONVERT="true"; shift ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export AWS_REGION="$REGION"

# ── Step 1: Convert pretty-printed arrays -> NDJSON ───────────────────────────
if [[ "$SKIP_CONVERT" == "true" ]]; then
  echo ">>> Skipping NDJSON conversion (--skip-convert)."
else
  echo ">>> Converting Discord JSON arrays to NDJSON in s3://${DATA_LAKE_BUCKET}/discord_ndjson/ ..."
  python3 "${SCRIPT_DIR}/src/convert_discord_to_ndjson.py" \
    --bucket "$DATA_LAKE_BUCKET" --profile "$PROFILE"
fi

# ── Step 2: Deploy/update the Athena stack ────────────────────────────────────
echo ""
echo ">>> Deploying Athena CloudFormation stack (surfalytics-athena)..."
AWS_PROFILE="$PROFILE" AWS_REGION="$REGION" DATA_LAKE_BUCKET="$DATA_LAKE_BUCKET" \
  bash "${SCRIPT_DIR}/../infrastructure/scripts/deploy-stack.sh" athena

echo ""
echo "Done."
echo "  Database:  surfalytics_discord"
echo "  Table:     surfalytics_discord.discord_messages"
echo "  Workgroup: surfalytics-athena"
echo ""
echo "Run a query:"
echo "  bash run_query.sh sql/sample_queries.sql   # runs the FIRST statement in the file"
echo "  bash run_query.sh --query 'SELECT count(*) FROM surfalytics_discord.discord_messages'"
