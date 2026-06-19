#!/usr/bin/env bash
# Run the dbt-core image locally against the us-west-2 Discord lakehouse.
# Exports short-lived credentials from the surfalytics-lab profile into the
# container (so it uses the same restricted user that has the dbt write perms).
#
# Usage:
#   bash run_dbt_local.sh                          # dbt build (run + test)
#   bash run_dbt_local.sh run --select fct_messages
#   bash run_dbt_local.sh test
#   bash run_dbt_local.sh build --full-refresh
#
# Optional env vars:
#   AWS_PROFILE    profile whose creds are injected (default: surfalytics-lab)
#   IMAGE          image to run (default: surfalytics-dbt-athena:latest)
#   DBT_AWS_REGION Athena/Glue/S3 region (default: us-west-2)
set -euo pipefail

PROFILE="${AWS_PROFILE:-surfalytics-lab}"
IMAGE="${IMAGE:-surfalytics-dbt-athena:latest}"
DBT_AWS_REGION="${DBT_AWS_REGION:-us-west-2}"

# Default command is `build`; pass any dbt args to override (run/test/--select ...).
DBT_ARGS=("$@")
if [[ ${#DBT_ARGS[@]} -eq 0 ]]; then
  DBT_ARGS=("build")
fi

echo ">>> Exporting credentials from profile '$PROFILE'..."
# `aws configure export-credentials --format env` emits `export KEY=VALUE` lines.
CRED_ENV="$(aws configure export-credentials --profile "$PROFILE" --format env)"
eval "$CRED_ENV"

echo ">>> Running: dbt ${DBT_ARGS[*]}  (region ${DBT_AWS_REGION})"
docker run --rm \
  -e AWS_ACCESS_KEY_ID \
  -e AWS_SECRET_ACCESS_KEY \
  -e AWS_SESSION_TOKEN \
  -e DBT_AWS_REGION="$DBT_AWS_REGION" \
  "$IMAGE" "${DBT_ARGS[@]}"
