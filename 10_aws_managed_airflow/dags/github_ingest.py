"""
GitHub -> S3 extraction logic for the MWAA DAG (Week 10).

Adapted from 03_aws_lambda/src/extract_github_data.py for Apache Airflow on MWAA:
  - Uses the stdlib `logging` module instead of `rich`, so output is captured by
    Airflow and shipped to CloudWatch (the MWAA Task log group).
  - Writes CSV with the stdlib `csv` module instead of pandas, so the only extra
    dependency MWAA must install is `requests` (boto3 ships with MWAA).

The 17 selected fields, the GitHub `since` pagination, the 403 rate-limit wait,
and the timestamped S3 key (github-data/github_repos_YYYYMMDD_HHMMSS.csv) all match
the other weeks so the output is identical.

Entry point used by the DAG:
    run_ingestion(target_rows, s3_bucket, s3_prefix, aws_region) -> str  (the S3 key)
"""

import csv
import io
import json
import logging
import os
import time
from datetime import datetime, timezone

import boto3
import requests

# --- Settings ---

GITHUB_API = "https://api.github.com/repositories"
DEFAULT_SECRET_NAME = "surfalytics/data-ingestion/github-token"
DEFAULT_REGION = "us-east-1"
# The CSV bucket is "surfalytics-raw-csv-<account-id>" (see iam.yaml /
# raw-csv-s3-stack.yaml). The account id is resolved at runtime via STS so the
# DAG works on any account without an Airflow Variable.
BUCKET_PREFIX = "surfalytics-raw-csv"
DEFAULT_S3_PREFIX = "github-data"
DEFAULT_TARGET_ROWS = 1000

# Column order for the CSV output (matches pick_fields below).
FIELDNAMES = [
    "id",
    "name",
    "full_name",
    "owner_login",
    "html_url",
    "description",
    "fork",
    "language",
    "stargazers_count",
    "forks_count",
    "open_issues_count",
    "size",
    "created_at",
    "updated_at",
    "pushed_at",
    "archived",
    "default_branch",
]

logger = logging.getLogger(__name__)


# --- GitHub Token ---


def get_github_token():
    """
    Get the GitHub API token.

    Checks two places in order:
      1. Environment variables: GITHUB_TOKEN or GH_TOKEN
      2. AWS Secrets Manager: reads the secret named in GITHUB_TOKEN_SECRET_NAME

    Returns:
        str or None: The token string, or None if no token was found.
    """
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        logger.debug("Found token in environment variable")
        return token.strip()

    secret_name = os.environ.get("GITHUB_TOKEN_SECRET_NAME", DEFAULT_SECRET_NAME)
    region = os.environ.get("AWS_REGION", DEFAULT_REGION)
    logger.debug("Looking for token in Secrets Manager: %s (%s)", secret_name, region)

    try:
        client = boto3.client("secretsmanager", region_name=region)
        resp = client.get_secret_value(SecretId=secret_name)
        secret = resp["SecretString"].strip()
    except Exception as e:
        logger.warning("Could not get token from Secrets Manager: %s", e)
        return None

    # The secret might be a plain token string or a JSON object
    if secret.startswith("{"):
        try:
            data = json.loads(secret)
            for key in ("github_token", "token", "GITHUB_TOKEN", "gh_token"):
                if key in data:
                    return data[key].strip()
        except json.JSONDecodeError:
            pass

    logger.debug("Got token from Secrets Manager")
    return secret


# --- GitHub API ---


def create_session(token):
    """
    Create a reusable HTTP session for the GitHub API.

    Sets the required Accept header. If a token is provided, adds it as a Bearer
    token so we get 5,000 requests/hour instead of 60.
    """
    session = requests.Session()
    session.headers["Accept"] = "application/vnd.github+json"
    if token:
        session.headers["Authorization"] = f"Bearer {token}"
    return session


def fetch_repos_page(session, since_id):
    """
    Fetch one page of repositories from the GitHub API.

    Uses the /repositories endpoint with `since` pagination (up to 100 repos per
    call). On HTTP 403 rate limit, waits until X-RateLimit-Reset and retries once.
    """
    params = {"per_page": 100}
    if since_id is not None:
        params["since"] = since_id

    logger.debug("Fetching repos page (since_id=%s)", since_id)
    response = session.get(GITHUB_API, params=params, timeout=30)

    if response.status_code == 403 and "rate limit" in response.text.lower():
        reset_time = float(response.headers.get("X-RateLimit-Reset", time.time() + 60))
        wait = max(reset_time - time.time(), 0) + 2
        logger.warning("Rate limited. Waiting %.0f seconds...", wait)
        time.sleep(wait)
        response = session.get(GITHUB_API, params=params, timeout=30)

    response.raise_for_status()

    remaining = response.headers.get("X-RateLimit-Remaining")
    limit = response.headers.get("X-RateLimit-Limit")
    if remaining and limit:
        logger.debug("Rate limit: %s/%s remaining", remaining, limit)

    return response.json()


def pick_fields(repo):
    """
    Pick the 17 fields we want from a single GitHub repository.
    Truncates description to 2000 characters.
    """
    owner = repo.get("owner") or {}
    return {
        "id": repo["id"],
        "name": repo.get("name"),
        "full_name": repo.get("full_name"),
        "owner_login": owner.get("login"),
        "html_url": repo.get("html_url"),
        "description": (repo.get("description") or "")[:2000],
        "fork": repo.get("fork"),
        "language": repo.get("language"),
        "stargazers_count": repo.get("stargazers_count"),
        "forks_count": repo.get("forks_count"),
        "open_issues_count": repo.get("open_issues_count"),
        "size": repo.get("size"),
        "created_at": repo.get("created_at"),
        "updated_at": repo.get("updated_at"),
        "pushed_at": repo.get("pushed_at"),
        "archived": repo.get("archived"),
        "default_branch": repo.get("default_branch"),
    }


def collect_repos(session, target_rows):
    """
    Fetch repositories page by page until we reach the target count.
    """
    rows = []
    since_id = None

    while len(rows) < target_rows:
        repos = fetch_repos_page(session, since_id)
        if not repos:
            logger.warning("No more repositories returned")
            break

        for repo in repos:
            rows.append(pick_fields(repo))

        since_id = repos[-1]["id"]
        logger.info("Collected %s rows (target %s)", len(rows), target_rows)

    return rows[:target_rows]


# --- Output ---


def rows_to_csv_bytes(rows):
    """Serialize a list of repository dicts to CSV bytes using the stdlib csv module."""
    buffer = io.StringIO()
    writer = csv.DictWriter(buffer, fieldnames=FIELDNAMES)
    writer.writeheader()
    writer.writerows(rows)
    return buffer.getvalue().encode("utf-8")


def upload_to_s3(rows, bucket, prefix, region):
    """
    Upload repository data as a timestamped CSV to S3.

    Generates a file name like github_repos_20260619_120000.csv.

    Returns:
        str: The S3 key that was written.
    """
    csv_body = rows_to_csv_bytes(rows)

    timestamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
    key = f"{prefix}/github_repos_{timestamp}.csv"

    logger.info("Uploading to s3://%s/%s ...", bucket, key)
    client = boto3.client("s3", region_name=region)
    client.put_object(Bucket=bucket, Key=key, Body=csv_body, ContentType="text/csv")
    logger.info("Uploaded s3://%s/%s (%s bytes)", bucket, key, len(csv_body))
    return key


# --- DAG entry point ---


def resolve_bucket(region):
    """Return the raw-csv bucket name: prefix + the current AWS account id (via STS)."""
    account_id = boto3.client("sts", region_name=region).get_caller_identity()["Account"]
    return f"{BUCKET_PREFIX}-{account_id}"


def run_ingestion(target_rows=None, s3_bucket=None, s3_prefix=None, aws_region=None):
    """
    Run the full GitHub -> S3 ingestion. Called by the Airflow PythonOperator task.

    Each argument falls back to its environment variable, then to a default:
        target_rows -> TARGET_ROWS -> 1000
        s3_bucket   -> S3_BUCKET   -> surfalytics-raw-csv-<account-id> (via STS)
        s3_prefix   -> S3_PREFIX   -> github-data
        aws_region  -> AWS_REGION  -> us-east-1

    Returns:
        str: The S3 key that was written (e.g. github-data/github_repos_...csv).
    """
    target_rows = int(target_rows or os.environ.get("TARGET_ROWS", DEFAULT_TARGET_ROWS))
    s3_prefix = s3_prefix or os.environ.get("S3_PREFIX", DEFAULT_S3_PREFIX)
    aws_region = aws_region or os.environ.get("AWS_REGION", DEFAULT_REGION)
    s3_bucket = s3_bucket or os.environ.get("S3_BUCKET") or resolve_bucket(aws_region)

    logger.info(
        "Starting ingestion: target_rows=%s, bucket=%s, prefix=%s, region=%s",
        target_rows, s3_bucket, s3_prefix, aws_region,
    )

    token = get_github_token()
    if token:
        logger.info("GitHub token found — 5,000 requests/hour")
    else:
        logger.warning("No token found — 60 requests/hour (unauthenticated)")

    session = create_session(token)
    rows = collect_repos(session, target_rows)
    logger.info("Collected %s rows total", len(rows))

    if not rows:
        raise RuntimeError("No rows collected from the GitHub API")

    key = upload_to_s3(rows, s3_bucket, s3_prefix, aws_region)
    logger.info("Done — wrote s3://%s/%s", s3_bucket, key)
    return key
