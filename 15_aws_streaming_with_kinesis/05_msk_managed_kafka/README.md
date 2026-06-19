# Exercise 5 — Amazon MSK (Managed Kafka)

> **Stretch exercise — a different streaming engine.** Exercises 1–4 all used **Kinesis** as the
> stream. This one swaps the engine for **Apache Kafka**, run for you by **Amazon MSK** (Managed
> Streaming for Apache Kafka). Same idea — producers write events, consumers read them — but Kafka
> is the open-source standard you'll meet at most companies, so it's worth knowing both.

## What you'll learn

- What **Apache Kafka** is and how it maps onto the concepts you already know from Kinesis.
- The Kafka vocabulary: **topic**, **partition**, **broker**, **consumer group**, **offset**.
- When teams pick **MSK (Kafka)** over **Kinesis** — and the trade-offs.

## Kinesis vs. Kafka — same shape, different words

You already learned streaming with Kinesis. Kafka is the same mental model with new names:

| Kinesis term | Kafka / MSK term | Plain meaning |
|---|---|---|
| Stream | **Topic** | The named pipe events flow through. |
| Shard | **Partition** | One ordered lane of a topic; more partitions = more throughput. |
| (managed by AWS) | **Broker** | A server that stores the topic's data. MSK runs a cluster of them. |
| Consumer + iterator | **Consumer group + offset** | A reader that remembers its position (offset) in each partition. |
| Partition key | **Message key** | The label that decides which partition a record lands in. |

The big difference: Kinesis is AWS-proprietary and dead simple; **Kafka is open-source, portable
across clouds, and has a huge ecosystem** (Kafka Connect, Schema Registry, ksqlDB), but you manage
more (brokers, topics, partitions, client config).

## How it works

```
                    ┌──────────────────────────────────────┐
  producer  ──────► │   MSK cluster (surfalytics-msk)        │
  (boto3 / kafka-   │   topic: github-events                 │
   python client)   │   ┌─────────┐ ┌─────────┐ ┌─────────┐  │
                    │   │ broker1 │ │ broker2 │ │ broker3 │  │
                    │   └─────────┘ └─────────┘ └─────────┘  │
                    └───────────────────┬────────────────────┘
                                        │  consumer group reads from its offset
                                        ▼
                              your consumer script (prints / writes to S3)
```

## When to use it / trade-offs

- **Use MSK (Kafka)** when you want the **open-source standard** — portable code, the Kafka
  ecosystem (Connect, Schema Registry), or you already have Kafka producers/consumers.
- **Use Kinesis** when you want the **simplest, most AWS-native** option with the least to manage.
- **Trade-offs:** MSK clusters are **always-on and the priciest streaming option here** (you pay for
  brokers by the hour). There's also more setup: a VPC, security groups, and client auth (IAM or
  SASL/SCRAM). MSK **Serverless** removes broker sizing but still bills while it exists.

## Simple steps (the exercise we'll build later)

> No resources yet — these are the steps the lab will follow. Reuses the Exercise 1 event generator.

1. **Create the cluster.** Deploy an MSK Serverless cluster (own CloudFormation stack
   `surfalytics-msk`, its own VPC + security group) with IAM authentication enabled.
2. **Create the topic.** From a small client (or a one-off Lambda/EC2 in the VPC), create the
   `github-events` topic with 3 partitions.
3. **Produce.** Run a producer (`kafka-python` or `confluent-kafka`) that sends the synthetic
   `{repo, actor, event_type, timestamp}` events to the topic, keyed by `repo`.
4. **Consume.** Run a consumer in a **consumer group**, print each message, and observe how offsets
   advance — restart it and watch it resume where it left off.
5. **(Stretch)** Wire **Kafka Connect** (S3 sink) or a Lambda trigger to land messages in S3, mirroring
   Exercise 2 (Firehose) but on Kafka.
6. **Tear down the same day** — `aws cloudformation delete-stack --stack-name surfalytics-msk`.

## Key terms

| Term | Meaning |
|---|---|
| **Apache Kafka** | The open-source distributed event-streaming platform MSK runs for you. |
| **Topic** | The named stream events are published to (Kinesis's "stream"). |
| **Partition** | One ordered lane of a topic (Kinesis's "shard"). |
| **Broker** | A server in the cluster that stores topic data. |
| **Consumer group** | A set of consumers that share the work of reading a topic. |
| **Offset** | A consumer's saved position in a partition (its bookmark). |
| **MSK Serverless** | MSK mode where AWS sizes/scales brokers for you — no capacity planning. |

## Further reading

- [What is Amazon MSK?](https://docs.aws.amazon.com/msk/latest/developerguide/what-is-msk.html)
- [Amazon MSK Serverless](https://docs.aws.amazon.com/msk/latest/developerguide/serverless.html)
- [Apache Kafka — introduction](https://kafka.apache.org/intro)

⬅️ Prev: [Exercise 4 — Managed Flink](../04_managed_flink/) ·
🏁 Back to [Week 15 overview](../)
