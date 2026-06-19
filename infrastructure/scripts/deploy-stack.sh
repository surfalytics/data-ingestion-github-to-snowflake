#!/usr/bin/env bash
# Deploy CloudFormation stacks for the surfalytics data ingestion pipeline.
#
# Usage:
#   bash infrastructure/scripts/deploy-stack.sh iam           # IAM policies + execution role
#   bash infrastructure/scripts/deploy-stack.sh serverless    # Serverless Framework deploy permissions
#   bash infrastructure/scripts/deploy-stack.sh batch         # AWS Batch infrastructure (ECR, compute env, job queue)
#   bash infrastructure/scripts/deploy-stack.sh stepfunctions # Step Functions pipeline (GitHub ingest Lambda)
#   bash infrastructure/scripts/deploy-stack.sh ecs           # ECS Fargate cluster + task definition
#   bash infrastructure/scripts/deploy-stack.sh glue          # Glue (Spark) job + dedicated Glue role
#   bash infrastructure/scripts/deploy-stack.sh glue-pyshell   # Glue Python Shell job + dedicated Glue role
#   bash infrastructure/scripts/deploy-stack.sh eventbridge  # EventBridge schedule → StartExecution on that state machine
#   bash infrastructure/scripts/deploy-stack.sh mwaa          # Managed Airflow (MWAA) env + VPC for the GitHub→S3 DAG
#   bash infrastructure/scripts/deploy-stack.sh athena        # Athena workgroup + Glue catalog DB/table over the Discord data lake
#   bash infrastructure/scripts/deploy-stack.sh dbt           # ECR repo + ECS task def for the dbt-core Athena/Iceberg image (Week 12)
#
# Optional env vars:
#   AWS_PROFILE      override the deploying profile (default: local)
#   AWS_REGION       override the target region    (default: us-east-1)
#   IAM_STACK_NAME   IAM stack name imported by the batch stack (default: surfalytics-iam)
#
# batch optional env vars (auto-discovered from default VPC in $AWS_REGION when unset):
#   BATCH_SUBNET_ID  subnet for the Fargate compute environment
#   BATCH_SG_ID      security group for the Fargate compute environment
#
# stepfunctions optional env vars (subnet/SG auto-discovered from default VPC when unset):
#   GITHUB_INGEST_FUNCTION_NAME  Lambda function name (default: surfalytics-github-ingest)
#   ECS_STACK_NAME               ECS stack name imported for cluster/task def (default: surfalytics-ecs)
#   ECS_SUBNET_ID                subnet for the ECS task in the full-pipeline state machine
#   ECS_SG_ID                    security group for the ECS task in the full-pipeline state machine
#
# eventbridge optional env vars:
#   STATE_MACHINE_ARN        full ARN; if unset, template uses StateMachineName in this account/region
#   STATE_MACHINE_NAME       default surfalytics-github-ingest-pipeline
#   SCHEDULE_EXPRESSION      default cron(0 6 * * ? *) (06:00 UTC daily)
#   SCHEDULE_INPUT           JSON for StartExecution (default {"target_rows":100})
#
# iam optional env var:
#   LAMBDA_ENV_KMS_KEY_ID  KMS key ID or ARN for CMK-encrypted Lambda env vars; creates a KMS grant
#
# athena / dbt optional env var:
#   DATA_LAKE_BUCKET  override the Discord data-lake bucket (default: surfalytics-data-lake-raw)
#   IAM_STACK_NAME    (dbt) IAM stack that exports the dbt task role ARN (default: surfalytics-iam)
#
# mwaa optional env vars:
#   MWAA_AIRFLOW_VERSION       Apache Airflow version       (template default: 2.10.3)
#   MWAA_ENVIRONMENT_CLASS     env class                    (template default: mw1.micro)
#   GITHUB_TOKEN_SECRET_NAME   Secrets Manager secret name  (template default: surfalytics/data-ingestion/github-token)
#   MWAA_REQUIREMENTS_PATH     requirements.txt path in the DAGs bucket; leave unset on the FIRST
#                              deploy (file must already exist). After uploading DAGs, redeploy
#                              with MWAA_REQUIREMENTS_PATH=requirements.txt to pin/add deps.
set -euo pipefail

SERVICE="${1:-}"
if [[ -z "$SERVICE" ]]; then
  echo "Usage: bash deploy-stack.sh <iam|serverless|batch|ecs|glue|glue-pyshell|stepfunctions|eventbridge|mwaa|athena|dbt>" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE="${AWS_PROFILE:-local}"
REGION="${AWS_REGION:-us-east-1}"
DEPLOY_OVERRIDES=()

case "$SERVICE" in
  iam)
    STACK_NAME="surfalytics-iam"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/iam.yaml"
    if [[ -n "${LAMBDA_ENV_KMS_KEY_ID:-}" ]]; then
      DEPLOY_OVERRIDES+=("LambdaEnvironmentKmsKeyId=${LAMBDA_ENV_KMS_KEY_ID}")
    fi
    ;;
  serverless)
    STACK_NAME="surfalytics-serverless"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/serverless.yaml"
    ;;
  batch)
    STACK_NAME="surfalytics-batch"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/batch.yaml"
    # Auto-discover default-VPC subnet and SG in the target REGION.
    # Prevents region-mismatch bugs when the AWS profile's default region
    # differs from the stack's deploy region.
    if [[ -z "${BATCH_SUBNET_ID:-}" ]]; then
      BATCH_SUBNET_ID=$(aws ec2 describe-subnets \
        --profile "$PROFILE" --region "$REGION" \
        --filters Name=default-for-az,Values=true \
        --query 'Subnets[0].SubnetId' --output text)
      echo "Auto-discovered subnet in $REGION: $BATCH_SUBNET_ID"
    fi
    if [[ -z "${BATCH_SG_ID:-}" ]]; then
      BATCH_SG_ID=$(aws ec2 describe-security-groups \
        --profile "$PROFILE" --region "$REGION" \
        --filters Name=group-name,Values=default \
        --query 'SecurityGroups[0].GroupId' --output text)
      echo "Auto-discovered security group in $REGION: $BATCH_SG_ID"
    fi
    if [[ -z "$BATCH_SUBNET_ID" || "$BATCH_SUBNET_ID" == "None" || \
          -z "$BATCH_SG_ID" || "$BATCH_SG_ID" == "None" ]]; then
      echo "Failed to resolve default subnet/SG in $REGION. Set BATCH_SUBNET_ID and BATCH_SG_ID explicitly." >&2
      exit 1
    fi
    IAM_STACK="${IAM_STACK_NAME:-surfalytics-iam}"
    DEPLOY_OVERRIDES=(
      "BatchSubnetId=${BATCH_SUBNET_ID}"
      "BatchSecurityGroupId=${BATCH_SG_ID}"
      "IAMStackName=${IAM_STACK}"
    )
    ;;
  stepfunctions)
    STACK_NAME="surfalytics-stepfunctions"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/step-functions.yaml"
    if [[ -n "${GITHUB_INGEST_FUNCTION_NAME:-}" ]]; then
      DEPLOY_OVERRIDES+=("GitHubIngestFunctionName=${GITHUB_INGEST_FUNCTION_NAME}")
    fi
    if [[ -n "${ECS_STACK_NAME:-}" ]]; then
      DEPLOY_OVERRIDES+=("EcsStackName=${ECS_STACK_NAME}")
    fi
    # Same auto-discovery as batch: keeps subnet/SG in the target REGION.
    if [[ -z "${ECS_SUBNET_ID:-}" ]]; then
      ECS_SUBNET_ID=$(aws ec2 describe-subnets \
        --profile "$PROFILE" --region "$REGION" \
        --filters Name=default-for-az,Values=true \
        --query 'Subnets[0].SubnetId' --output text)
      echo "Auto-discovered ECS subnet in $REGION: $ECS_SUBNET_ID"
    fi
    if [[ -z "${ECS_SG_ID:-}" ]]; then
      ECS_SG_ID=$(aws ec2 describe-security-groups \
        --profile "$PROFILE" --region "$REGION" \
        --filters Name=group-name,Values=default \
        --query 'SecurityGroups[0].GroupId' --output text)
      echo "Auto-discovered ECS security group in $REGION: $ECS_SG_ID"
    fi
    DEPLOY_OVERRIDES+=("EcsSubnetId=${ECS_SUBNET_ID}")
    DEPLOY_OVERRIDES+=("EcsSecurityGroupId=${ECS_SG_ID}")
    ;;
  ecs)
    STACK_NAME="surfalytics-ecs"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/ecs.yaml"
    ;;
  glue)
    STACK_NAME="surfalytics-glue"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/glue.yaml"
    # Glue is fully managed — no subnet/SG discovery needed.
    # The PySpark script must already be in S3 (09_aws_glue_pyspark_query_github_api/deploy.sh
    # uploads it before invoking this). Glue reads it from S3 at each run.
    ;;
  glue-pyshell)
    STACK_NAME="surfalytics-glue-python-shell"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/glue-python-shell.yaml"
    # Glue is fully managed — no subnet/SG discovery needed.
    # The Python Shell script must already be in S3 (08_aws_glue_python_shell_query_github_api/deploy.sh
    # uploads it before invoking this). Glue reads it from S3 at each run.
    ;;
  eventbridge)
    STACK_NAME="surfalytics-eventbridge-github-ingest"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/eventbridge-github-ingest-schedule.yaml"
    if [[ -n "${STATE_MACHINE_ARN:-}" ]]; then
      DEPLOY_OVERRIDES+=("StateMachineArn=${STATE_MACHINE_ARN}")
    fi
    if [[ -n "${STATE_MACHINE_NAME:-}" ]]; then
      DEPLOY_OVERRIDES+=("StateMachineName=${STATE_MACHINE_NAME}")
    fi
    if [[ -n "${SCHEDULE_EXPRESSION:-}" ]]; then
      DEPLOY_OVERRIDES+=("ScheduleExpression=${SCHEDULE_EXPRESSION}")
    fi
    if [[ -n "${SCHEDULE_INPUT:-}" ]]; then
      DEPLOY_OVERRIDES+=("ScheduleExecutionInput=${SCHEDULE_INPUT}")
    fi
    ;;
  mwaa)
    STACK_NAME="surfalytics-mwaa"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/mwaa.yaml"
    # Self-contained: the template creates its own VPC + subnets, so there is no
    # subnet/SG discovery here. MWAA environment creation takes ~20-30 minutes.
    if [[ -n "${MWAA_AIRFLOW_VERSION:-}" ]]; then
      DEPLOY_OVERRIDES+=("AirflowVersion=${MWAA_AIRFLOW_VERSION}")
    fi
    if [[ -n "${MWAA_ENVIRONMENT_CLASS:-}" ]]; then
      DEPLOY_OVERRIDES+=("EnvironmentClass=${MWAA_ENVIRONMENT_CLASS}")
    fi
    if [[ -n "${GITHUB_TOKEN_SECRET_NAME:-}" ]]; then
      DEPLOY_OVERRIDES+=("GitHubTokenSecretName=${GITHUB_TOKEN_SECRET_NAME}")
    fi
    if [[ -n "${MWAA_REQUIREMENTS_PATH:-}" ]]; then
      DEPLOY_OVERRIDES+=("RequirementsS3Path=${MWAA_REQUIREMENTS_PATH}")
    fi
    ;;
  athena)
    STACK_NAME="surfalytics-athena"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/athena.yaml"
    # Fully managed — no subnet/SG discovery. The NDJSON copy must already exist
    # in S3 (11_aws_athena_data_lake/src/convert_discord_to_ndjson.py materializes it).
    if [[ -n "${DATA_LAKE_BUCKET:-}" ]]; then
      DEPLOY_OVERRIDES+=("DataLakeBucket=${DATA_LAKE_BUCKET}")
    fi
    ;;
  dbt)
    STACK_NAME="surfalytics-dbt"
    TEMPLATE="${SCRIPT_DIR}/../cloudformation/dbt.yaml"
    # ECR repo + ECS task def for the dbt-core image (Week 12). Deployed in us-east-1
    # (with the rest of the repo) but the container targets Athena in us-west-2.
    # Imports the dbt task role from the IAM stack — deploy iam first.
    DEPLOY_OVERRIDES+=("IAMStackName=${IAM_STACK_NAME:-surfalytics-iam}")
    if [[ -n "${DATA_LAKE_BUCKET:-}" ]]; then
      DEPLOY_OVERRIDES+=("DataLakeBucket=${DATA_LAKE_BUCKET}")
    fi
    ;;
  *)
    echo "Unknown service '${SERVICE}'. Use: iam, serverless, batch, ecs, glue, glue-pyshell, stepfunctions, eventbridge, mwaa, athena, or dbt." >&2
    exit 1
    ;;
esac

echo "Profile: $PROFILE  Stack: $STACK_NAME  Region: $REGION"
echo "Template: $(basename "$TEMPLATE")"
echo ""

DEPLOY_CMD=(
  aws cloudformation deploy
  --profile "$PROFILE"
  --region "$REGION"
  --stack-name "$STACK_NAME"
  --template-file "$TEMPLATE"
  --capabilities CAPABILITY_NAMED_IAM
)
if [[ ${#DEPLOY_OVERRIDES[@]} -gt 0 ]]; then
  DEPLOY_CMD+=(--parameter-overrides "${DEPLOY_OVERRIDES[@]}")
fi
"${DEPLOY_CMD[@]}"

echo ""
echo "Stack outputs:"
aws cloudformation describe-stacks \
  --profile "$PROFILE" \
  --region "$REGION" \
  --stack-name "$STACK_NAME" \
  --query 'Stacks[0].Outputs[].[OutputKey,OutputValue]' \
  --output table
