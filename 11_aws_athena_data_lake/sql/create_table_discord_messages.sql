-- Manual alternative to the Glue table created by infrastructure/cloudformation/athena.yaml.
-- Run in the Athena console (or via run_query.sh) if you are NOT using CloudFormation.
--
-- Reads NDJSON (one JSON object per line) produced by
-- 11_aws_athena_data_lake/src/convert_discord_to_ndjson.py. Pretty-printed JSON
-- arrays under discord/ will NOT parse with this SerDe — convert them first.
--
-- Partition projection makes the dt=date partition self-describing from the S3
-- path, so no crawler / MSCK REPAIR / ALTER TABLE ADD PARTITION is ever needed.

CREATE EXTERNAL TABLE IF NOT EXISTS surfalytics_discord.discord_messages (
  message_id   string,
  channel_name string,
  channel_id   string,
  thread_name  string,
  thread_id    string,
  author       string,
  author_id    string,
  content      string,
  `timestamp`  string,
  attachments  array<string>,
  reactions    array<struct<emoji:string,count:int>>
)
PARTITIONED BY (dt string)
ROW FORMAT SERDE 'org.openx.data.jsonserde.JsonSerDe'
WITH SERDEPROPERTIES ('ignore.malformed.json' = 'true')
STORED AS INPUTFORMAT 'org.apache.hadoop.mapred.TextInputFormat'
OUTPUTFORMAT 'org.apache.hadoop.hive.ql.io.HiveIgnoreKeyTextOutputFormat'
LOCATION 's3://surfalytics-data-lake-raw/discord_ndjson/'
TBLPROPERTIES (
  'classification'             = 'json',
  'projection.enabled'         = 'true',
  'projection.dt.type'         = 'date',
  'projection.dt.range'        = '2023-10-28,NOW',
  'projection.dt.format'       = 'yyyy-MM-dd',
  'projection.dt.interval'     = '1',
  'projection.dt.interval.unit'= 'DAYS',
  'storage.location.template'  = 's3://surfalytics-data-lake-raw/discord_ndjson/${dt}/'
);
