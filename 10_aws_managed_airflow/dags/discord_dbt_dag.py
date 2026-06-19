"""
Week 12 — MWAA DAG: run the dbt-core (Athena/Iceberg) image on ECS Fargate.

SCAFFOLD — paused on creation and NOT runnable until the later wiring step below.
It launches the `surfalytics-dbt-athena-task` ECS task definition (built in Week 12,
infrastructure/cloudformation/dbt.yaml) which runs `dbt build` against the Discord
lakehouse, materializing the Iceberg dims/facts in surfalytics_discord_marts.

The dbt container targets Athena/Glue/S3 in us-west-2 (set in the task def env), while
ECS itself runs in us-east-1 next to MWAA — so the cluster/subnets/SG below are us-east-1.

Prerequisites (all in place):
  - Image + ECS task def:  bash 12_aws_athena_dbt_core/deploy.sh
  - MWAA role granted ecs:RunTask / iam:PassRole / ecs:DescribeTasks (mwaa.yaml)
  - ECS cluster surfalytics-github-ingest-cluster exists
  - This DAG uploaded:  bash infrastructure/scripts/upload-mwaa-dags.sh
To run: unpause + trigger `discord_dbt_iceberg` in the Airflow UI.

Configuration is hardcoded below (no Airflow Variables). Adjust the constants if the
cluster, task definition, region, or default-VPC networking change.
"""

from datetime import datetime

from airflow import DAG
from airflow.providers.amazon.aws.operators.ecs import EcsRunTaskOperator

# ── ECS run config (us-east-1, with MWAA + the rest of the repo) ──────────────
CLUSTER = "surfalytics-github-ingest-cluster"
TASK_DEFINITION = "surfalytics-dbt-athena-task"
REGION = "us-east-1"
# Default-VPC subnets + security group in us-east-1 (public; task gets a public IP
# so it can reach Athena/Glue in us-west-2 and pull the image from ECR).
SUBNETS = ["subnet-d2a92ced", "subnet-ce1072aa"]   # default VPC vpc-c4f16abc
SECURITY_GROUPS = ["sg-8ef14dfb"]                  # default SG of that same VPC
DBT_COMMAND = ["build"]

default_args = {
    "owner": "surfalytics",
    "retries": 0,
}

with DAG(
    dag_id="discord_dbt_iceberg",
    description="Run dbt-core (Athena/Iceberg) on ECS Fargate to build the Discord marts.",
    schedule="@daily",
    start_date=datetime(2026, 1, 1),
    catchup=False,
    max_active_runs=1,
    is_paused_upon_creation=True,
    default_args=default_args,
    tags=["dbt", "athena", "iceberg", "discord"],
) as dag:
    run_dbt = EcsRunTaskOperator(
        task_id="dbt_build",
        cluster=CLUSTER,
        task_definition=TASK_DEFINITION,
        launch_type="FARGATE",
        region_name=REGION,
        overrides={
            "containerOverrides": [
                {
                    "name": "dbt",
                    "command": DBT_COMMAND,
                }
            ]
        },
        network_configuration={
            "awsvpcConfiguration": {
                "subnets": SUBNETS,
                "securityGroups": SECURITY_GROUPS,
                "assignPublicIp": "ENABLED",
            }
        },
        # Stream the dbt container logs into the Airflow task log.
        awslogs_group="/aws/ecs/surfalytics-dbt-athena",
        awslogs_stream_prefix="dbt/dbt",
        awslogs_region=REGION,
    )
