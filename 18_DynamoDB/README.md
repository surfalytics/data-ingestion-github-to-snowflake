# Week 18 — DynamoDB as a Source (and its Streams)

> **Tutorial week.** This folder teaches the other common database shape a Data Engineer ingests
> from: a **NoSQL key-value store**, Amazon **DynamoDB** — and how to capture its changes with
> **DynamoDB Streams**. Read first, build later — nothing is created just by reading.

## Why this week exists

Week 17 covered CDC from a **relational** database (RDS, rows and columns). But a huge amount of
application data lives in **DynamoDB** — a serverless NoSQL store used for high-traffic app
backends (user sessions, carts, IoT device state). As a DE you'll be asked to get that data into the
lake too. DynamoDB looks different from SQL, so the ingestion patterns are different.

| | RDS / SQL (Week 17) | DynamoDB (this week) |
|---|---|---|
| Data model | Tables, rows, joins, schema | Items (JSON-like), key-value, schemaless |
| Scaling | Vertical-ish, you size it | Serverless, scales automatically |
| Query | Flexible SQL | By **key** only (or via secondary indexes) |
| Change capture | DMS reads the WAL | **DynamoDB Streams** (a built-in change feed) |

## Core DynamoDB concepts (the minimum you need)

- **Item** — one record, like a JSON object (e.g. `{ "repo": "x/y", "stars": 42 }`).
- **Partition key** — the required primary key that decides where an item is stored and how you look
  it up. Optionally paired with a **sort key** for ordering within a partition.
- **No joins, no scans-as-a-habit** — you fetch by key. Querying "all items" (a `Scan`) is expensive
  and is exactly why you *export* to S3/Athena for analytics instead.

## Two ways to ingest it (what you'll learn)

```
                                       ┌──────────────────────────────────────────┐
  (1) Bulk / snapshot                  │  Export to S3  →  Athena / Glue            │
  ──────────────────────────────────►  │  point-in-time table dump, no code         │
                                       └──────────────────────────────────────────┘
  ┌──────────────┐
  │  DynamoDB     │
  │  table        │
  │ github_events │
  └──────┬───────┘
         │ (2) Continuous / CDC
         ▼
  ┌──────────────┐   each insert/modify/remove   ┌──────────────┐
  │ DynamoDB      │ ─────────────────────────────►│ Lambda        │ ──► S3 (append change)
  │ Streams       │   (the table's change feed)   │ consumer      │
  └──────────────┘                                └──────────────┘
```

1. **Bulk snapshot** — DynamoDB's **Export to S3** feature dumps the whole table to S3 (as
   DynamoDB-JSON) with no code, which you then query with Athena/Glue. Good for periodic analytics.
2. **Continuous CDC** — turn on **DynamoDB Streams** so every item change (insert/modify/remove) is
   emitted as an event, and wire a **Lambda** to it (same event-source-mapping idea as Week 15
   Exercise 3) to append changes to S3 in near real time.

## Key terms

| Term | Plain meaning |
|---|---|
| **Item** | One record in a table — a JSON-like bag of attributes. |
| **Partition key** | The primary key used to store and fetch an item. |
| **Sort key** | Optional second key that orders items sharing a partition key. |
| **DynamoDB Streams** | A built-in, ordered feed of every change made to the table. |
| **Stream view type** | What each change event includes — `NEW_IMAGE`, `OLD_IMAGE`, or both. |
| **Export to S3** | A no-code, point-in-time dump of the full table to S3 for analytics. |
| **Event source mapping** | The AWS wiring that pushes stream records into a Lambda automatically. |

## Simple steps (the exercise we'll build later)

> No resources yet — these are the steps the lab will follow. Reuses the synthetic
> `{repo, actor, event_type, timestamp}` events from Week 15.

1. **Create the table.** Deploy a DynamoDB table `github_events` (own stack `surfalytics-dynamodb`),
   partition key `repo`, sort key `timestamp`, with **Streams enabled** (`NEW_AND_OLD_IMAGES`).
2. **Write items.** Run a small `boto3` producer that `put_item`s synthetic events into the table.
3. **Path A — bulk:** trigger **Export to S3** (point-in-time) and query the dump with an Athena
   table (Week 11 pattern).
4. **Path B — CDC:** attach a **Lambda** to the stream that flattens each change event and appends it
   to `s3://…/dynamodb-cdc/`; then `update_item` / `delete_item` and watch changes flow to S3.
5. **Tear down the same day** — `aws cloudformation delete-stack --stack-name surfalytics-dynamodb`.

## ⚠️ Cost & teardown

On-demand DynamoDB + Streams are cheap at this scale, but still delete the `surfalytics-dynamodb`
stack when done so nothing lingers. Reading this page costs nothing.

## Further reading

- [What is Amazon DynamoDB?](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Introduction.html)
- [DynamoDB Streams](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Streams.html)
- [Exporting DynamoDB table data to Amazon S3](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/S3DataExport.HowItWorks.html)
