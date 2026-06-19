#!/usr/bin/env bash
# Run a single Athena query against the surfalytics-athena workgroup, wait for it
# to finish, and print the results.
#
# Usage:
#   bash run_query.sh --query 'SELECT count(*) FROM surfalytics_discord.discord_messages'
#   bash run_query.sh sql/create_table_discord_messages.sql   # runs the FIRST statement in the file
#   bash run_query.sh path/to/file.sql
#
# Athena runs one statement per execution. When given a .sql file, this script
# strips `--` comments and submits everything up to the first semicolon.
#
# Optional env vars:
#   AWS_PROFILE     profile that runs the query (default: surfalytics-lab)
#   AWS_REGION      (default: us-west-2 — where the data-lake bucket + workgroup live)
#   ATHENA_WORKGROUP (default: surfalytics-athena)
#   ATHENA_DATABASE  (default: surfalytics_discord)
set -euo pipefail

PROFILE="${AWS_PROFILE:-surfalytics-lab}"
REGION="${AWS_REGION:-us-west-2}"
WORKGROUP="${ATHENA_WORKGROUP:-surfalytics-athena}"
DATABASE="${ATHENA_DATABASE:-surfalytics_discord}"
QUERY=""

if [[ $# -eq 0 ]]; then
  echo "Usage: bash run_query.sh --query '<SQL>' | <file.sql>" >&2
  exit 1
fi

if [[ "$1" == "--query" ]]; then
  QUERY="${2:-}"
  [[ -z "$QUERY" ]] && { echo "--query needs a SQL string" >&2; exit 1; }
else
  [[ -f "$1" ]] || { echo "File not found: $1" >&2; exit 1; }
  # Drop comment lines, then take everything up to the first semicolon.
  QUERY=$(grep -v '^\s*--' "$1" | awk 'BEGIN{RS=";"} NR==1{print}' | sed '/^[[:space:]]*$/d')
  [[ -z "$QUERY" ]] && { echo "No SQL statement found in $1" >&2; exit 1; }
fi

export AWS_REGION="$REGION"

echo ">>> Running query in workgroup '$WORKGROUP' (database '$DATABASE')"
echo "----------------------------------------------------------------"
echo "$QUERY"
echo "----------------------------------------------------------------"

QUERY_ID=$(aws athena start-query-execution \
  --profile "$PROFILE" --region "$REGION" \
  --work-group "$WORKGROUP" \
  --query-execution-context "Database=${DATABASE}" \
  --query-string "$QUERY" \
  --query 'QueryExecutionId' --output text)

echo "Query execution id: $QUERY_ID"
echo ">>> Waiting for completion..."

while true; do
  STATE=$(aws athena get-query-execution \
    --profile "$PROFILE" --region "$REGION" \
    --query-execution-id "$QUERY_ID" \
    --query 'QueryExecution.Status.State' --output text)
  case "$STATE" in
    SUCCEEDED) echo "    State: SUCCEEDED"; break ;;
    FAILED|CANCELLED)
      REASON=$(aws athena get-query-execution \
        --profile "$PROFILE" --region "$REGION" \
        --query-execution-id "$QUERY_ID" \
        --query 'QueryExecution.Status.StateChangeReason' --output text)
      echo "    State: $STATE — $REASON" >&2
      exit 1 ;;
    *) sleep 2 ;;
  esac
done

echo ""
echo "Results:"
aws athena get-query-results \
  --profile "$PROFILE" --region "$REGION" \
  --query-execution-id "$QUERY_ID" \
  --query 'ResultSet.Rows[].Data[].VarCharValue' \
  --output table

RESULT_PATH=$(aws athena get-query-execution \
  --profile "$PROFILE" --region "$REGION" \
  --query-execution-id "$QUERY_ID" \
  --query 'QueryExecution.ResultConfiguration.OutputLocation' --output text)
echo ""
echo "Full results CSV: $RESULT_PATH"
