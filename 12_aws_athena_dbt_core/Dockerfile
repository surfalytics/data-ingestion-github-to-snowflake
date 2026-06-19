FROM python:3.11-slim

ENV PIP_NO_CACHE_DIR=1 \
    PYTHONUNBUFFERED=1 \
    DBT_PROFILES_DIR=/dbt

# Install dbt-core + dbt-athena-community first (own layer, cached across project edits).
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt

# Copy the dbt project and resolve packages (dbt_utils) at build time.
WORKDIR /dbt
COPY dbt_discord/ /dbt/
RUN dbt deps

# `dbt build` runs models + tests. Override the command for run/test/etc.
#   docker run ... surfalytics-dbt-athena run --select fct_messages
ENTRYPOINT ["dbt"]
CMD ["build"]
