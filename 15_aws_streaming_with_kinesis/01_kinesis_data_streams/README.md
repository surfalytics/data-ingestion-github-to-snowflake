# Exercise 1 — Kinesis Data Streams (producer & consumer)

> The foundation of the whole week. Here you learn what a stream actually *is* by doing the two
> most basic things: putting records on, and reading them back. Everything in Exercises 2–4 just
> replaces "read them back yourself" with a managed AWS service.

## What you'll learn

- What a Kinesis **Data Stream** is and why it's different from a file or a database table.
- The two roles around a stream: **producers** (put data in) and **consumers** (read data out).
- How **shards**, **partition keys**, and **iterators** decide ordering and where you start reading.

## The concept in plain English

Picture a **conveyor belt** running through a warehouse. Workers on one side keep dropping boxes
onto the belt (that's the **producer**). Workers on the other side pick boxes off and do something
with them (that's the **consumer**). The belt keeps moving whether or not anyone is watching it.

A Kinesis Data Stream is that belt for data:

- Each **box** is a **record** — a tiny blob of bytes, usually a JSON event like
  `{"event_type": "star", "repo": "pandas", "actor": "alice", "ts": "..."}`.
- The belt remembers recent boxes for a while (default **24 hours**, the *retention period*), so a
  consumer that shows up late can still catch up. It is **not** a queue that deletes on read —
  many consumers can each read the same records independently.
- A wide belt can have several parallel **lanes** — those are **shards**.

A **partition key** is the label you stamp on each box that decides *which lane* it rides on.
Records with the same partition key always land on the same shard, which keeps them in order
relative to each other. (For this exercise one shard is plenty — you don't need to think about
lanes yet.)

An **iterator** is your starting bookmark when you begin reading:

- **TRIM_HORIZON** — "start from the oldest record still on the belt" (replay everything).
- **LATEST** — "ignore the past, only show me records that arrive from now on."

## Key terms

| Term | Meaning |
|---|---|
| **Data stream** | The always-on, ordered, replayable pipe of records. |
| **Record** | One unit of data on the stream (bytes — we'll put JSON). |
| **Producer** | Code that calls `PutRecord` / `PutRecords` to add data. |
| **Consumer** | Code that calls `GetShardIterator` + `GetRecords` to read data. |
| **Shard** | A throughput lane (~1 MB/s or 1,000 records/s in, ~2 MB/s out). |
| **Partition key** | Per-record label that maps a record to a shard and preserves order. |
| **Iterator** | Where to begin reading: `TRIM_HORIZON` (oldest) or `LATEST` (new only). |
| **Retention** | How long the stream keeps records (default 24h, up to 365 days). |

## How it works

```
  synthetic        ┌──────────────────────────────┐        polling
  event     ──────►│   surfalytics-events-stream   │──────► consumer.py
  generator        │   (1 shard, JSON records)     │        (prints each
  (producer.py)    └──────────────────────────────┘         record it reads)
   PutRecords            holds ~24h of records           GetShardIterator + GetRecords
```

The producer and the consumer are two separate programs running at the same time. The producer
doesn't know or care who's reading; the consumer just keeps asking the stream "anything new?" in a
loop.

## When to use it / trade-offs

- **Use a raw Data Stream** when you want full control over *how* records are read — custom logic,
  your own pace, replaying history, or fanning out to multiple independent consumers.
- **The trade-off:** you write and run the consumer yourself, including the polling loop, keeping
  track of your position, and scaling. That's a lot of plumbing.
- Exercises 2 and 3 exist precisely because that plumbing is tedious — Firehose and Lambda are
  AWS's two "don't make me write a consumer" answers.

## What we'll build (preview — no code yet)

In the hands-on lab for this exercise you'll later create:

1. A **Kinesis Data Stream** (`surfalytics-events-stream`, 1 shard) via CloudFormation.
2. A **producer** (`producer.py`) that uses the synthetic generator to push a few events per second
   onto the stream with `put_records`.
3. A **consumer** (`consumer.py`) that opens a shard iterator (`--latest` or `--trim-horizon`),
   loops on `get_records`, and prints each event.

You'll run the consumer in one terminal and the producer in another, and watch events flow across.

## Further reading

- [Amazon Kinesis Data Streams — key concepts](https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html)
- [Writing to streams (producers)](https://docs.aws.amazon.com/streams/latest/dev/building-producers.html)
- [Reading from streams (consumers)](https://docs.aws.amazon.com/streams/latest/dev/building-consumers.html)

➡️ Next: [Exercise 2 — Data Firehose to S3](../02_data_firehose_to_s3/)
