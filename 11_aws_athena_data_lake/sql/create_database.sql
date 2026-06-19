-- Manual alternative to the Glue database created by infrastructure/cloudformation/athena.yaml.
-- Run in the Athena console (or via run_query.sh) if you are NOT using CloudFormation.
CREATE DATABASE IF NOT EXISTS surfalytics_discord
COMMENT 'Surfalytics Discord message exports (data lake)';
