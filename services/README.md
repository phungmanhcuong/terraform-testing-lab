# Tests for six AWS services

[Back to the start](../README.md)

Six small modules, 38 faults. All checks here run **without an AWS login and cost nothing**: `./run-services.sh`, about 1 minute.

```mermaid
flowchart LR
    f["38 faults"] --> c["<b>33 caught</b><br/>static 11, mocked 32,<br/>offline plan 4"]
    f --> n["<b>5 not caught</b><br/>3 need a test on real AWS"]
    classDef good fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef bad fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class c good
    class n bad
```

| Module | Caught | Not caught offline |
|---|---|---|
| [Lambda](#lambda) | 5 of 7 | handler name wrong, retired runtime |
| [API Gateway](#api-gateway) | 8 of 8 | |
| [OpenSearch](#opensearch) | 6 of 7 | incomplete instance type |
| [DynamoDB events](#dynamodb-events) | 5 of 6 | no start position |
| [SQS](#sqs) | 5 of 5 | |
| [S3](#s3) | 4 of 5 | cheaper storage too early |

**These modules have not been created on real AWS.** Two of the 5 faults were checked with the AWS CLI (`results/aws-cli/`):

- **OpenSearch, incomplete instance type:** AWS does not know `t3.small`.
- **S3, cheaper storage too early:** AWS **accepts** 10 days. So this is a question of cost, not an error, and only a test that states the wanted value can find it.

For the other three (handler name, retired runtime, no start position) it is expected, not measured, that AWS shows the fault.

## How the services fit together

```mermaid
flowchart LR
    client(["Client"]) -->|"signed request"| api["API Gateway"]
    api --> fn["Lambda"]
    fn --> db[("DynamoDB")]
    db -->|"new items"| ev["Lambda"]
    ev --> os[("OpenSearch")]
    ev -.->|"after 3 retries"| dead["SQS, failed messages"]
    q["SQS queue"] -.->|"after 3 tries"| dead2["SQS, failed messages"]
```

This is a typical use of five of them; the S3 bucket stands alone. In the lab each module is tested alone, with fixed names in place of the others.

## What to test in each service

```mermaid
flowchart TD
    q{"What can go wrong<br/>without any error?"}
    q --> a["Access too wide"] --> a1["API route open to everyone<br/>Lambda permission without source<br/>OpenSearch policy for everyone<br/>S3 public access"]
    q --> l["Data is lost"] --> l1["SQS without a failed-messages queue<br/>S3 rule deletes current files<br/>Stream without a failure queue"]
    q --> s["Nothing happens"] --> s1["API without auto_deploy<br/>Stream filter misspelled<br/>Expiry on the wrong column"]
    q --> c["Cost grows"] --> c1["Logs kept forever<br/>API without a limit<br/>Retries without end"]
```

Terraform accepts all of these. Only a test that states the wanted value, or a security scanner, finds them.

## Lambda

```mermaid
flowchart LR
    role["Role ARN<br/>(made elsewhere)"] --> fn["Function<br/>Python 3.13, 256 MB, 10 s"]
    code["Code and its hash"] --> fn
    table["Table name"] --> fn
    fn --> lg["Log group<br/>/aws/lambda/name<br/>30 days"]
```

| Fault | What was changed | Static | Mocked | Offline plan |
|---|---|---|---|---|
| 1 handler name wrong | handler `app.main` does not exist in the code | - | - | - |
| 2 default memory too small | default memory is 64 MB; Lambda needs 128 | - | **caught** | **caught** |
| 3 runtime retired | runtime `python3.7`, which AWS no longer accepts | - | - | - |
| 4 log group name wrong | log group `/lambda/<name>`, which Lambda does not write to | - | **caught** | - |
| 5 logs kept forever | no retention | - | **caught** | - |
| 6 code change not seen | no `source_code_hash` | - | **caught** | - |
| 7 table setting misspelled | the setting is called `TABEL` | - | **caught** | - |

`terraform validate` misses fault 2, because the value comes from a variable. A plan with the default value finds it.

## API Gateway

```mermaid
flowchart LR
    c(["Client"]) -->|"GET /items/7<br/>signed with IAM"| st["Stage $default<br/>10 requests per second"]
    st --> r["Route<br/>GET /items/{id}"] --> i["Integration<br/>payload 2.0"] --> p{"Permission:<br/>this route only"} --> f["Lambda"]
```

| Fault | What was changed | Static | Mocked | Offline plan |
|---|---|---|---|---|
| 1 any api may call function | permission without `source_arn` | **caught** | **caught** | - |
| 2 permission for wrong service | permission for EventBridge instead of API Gateway | - | **caught** | - |
| 3 route without slash | route `GET items/{id}` | - | **caught** | - |
| 4 payload version unknown | payload version 3.0, which does not exist | **caught** | **caught** | **caught** |
| 5 changes do not go live | `auto_deploy` is off | - | **caught** | - |
| 6 integration type wrong | type `LAMBDA_PROXY`, which does not exist | **caught** | **caught** | **caught** |
| 7 no request limit | no throttling | - | **caught** | - |
| 8 route is open | anyone may call the route | - | **caught** | - |

## OpenSearch

```mermaid
flowchart LR
    role["Client role"] -->|"HTTPS, TLS 1.2"| p{"Policy:<br/>this role only"}
    p --> n1["Node 1<br/>zone A"]
    p --> n2["Node 2<br/>zone B"]
    n1 <-->|encrypted| n2
    n1 --> d1[("Encrypted disk")]
    n2 --> d2[("Encrypted disk")]
```

| Fault | What was changed | Static | Mocked | Offline plan |
|---|---|---|---|---|
| 1 disk not encrypted | no encryption on disk | **caught** | **caught** | - |
| 2 http allowed | HTTP without encryption is accepted | **caught** | **caught** | - |
| 3 everyone has access | policy for everyone | **caught** | **caught** | - |
| 4 both nodes in one zone | zone awareness is always off | - | **caught** | - |
| 5 name limit too long | the rule allows 40 characters; AWS allows 28 | - | **caught** | - |
| 6 instance type incomplete | instance type without `.search` | - | - | - |
| 7 old tls allowed | TLS 1.0 is accepted | **caught** | **caught** | - |

**The offline plan is not fully offline here.** The AWS provider asks OpenSearch for compatible versions, and sends the domain name with the fake keys. AWS answers 403 and the plan goes on. In the other five modules the debug log shows no request to AWS.

## DynamoDB events

```mermaid
flowchart LR
    t[("Table<br/>items expire at expires_at")] --> s["Stream<br/>old and new values"]
    s --> f{"eventName<br/>= INSERT?"}
    f -->|yes| fn["Lambda"]
    f -->|no| x["Ignored"]
    fn -->|"error: up to 3 retries,<br/>batch is split"| fn
    fn -->|"still an error"| q["Queue for failed changes"]
```

| Fault | What was changed | Static | Mocked | Offline plan |
|---|---|---|---|---|
| 1 no start position | no `starting_position` | - | - | - |
| 2 retries without end | no limit of retries | - | **caught** | - |
| 3 failed events are lost | no queue for failed changes | **caught** | **caught** | - |
| 4 stream has keys only | the stream carries the keys only | - | **caught** | - |
| 5 expiry column wrong | expiry reads the column `expires` | - | **caught** | - |
| 6 filter misspelled | the filter says `eventname` | - | **caught** | - |

The table itself has 23 more faults: see [How the tests work](../docs/how-the-tests-work.md).

## SQS

```mermaid
stateDiagram-v2
    [*] --> Waiting: message arrives
    Waiting --> Hidden: taken
    Hidden --> [*]: done, deleted
    Hidden --> Waiting: time is over
    Waiting --> Failed: taken 3 times already
    Failed --> [*]: deleted 14 days after it was sent
```

A message stays hidden for 6 times the function timeout.

| Fault | What was changed | Static | Mocked | Offline plan |
|---|---|---|---|---|
| 1 message visible too early | visibility timeout is always 30 s | **caught** | **caught** | - |
| 2 failed messages are lost | no link to the queue for failed messages | - | **caught** | - |
| 3 fifo name without ending | a FIFO queue without `.fifo` in its name | - | - | **caught** |
| 4 queue not encrypted | the main queue is not encrypted | **caught** | **caught** | - |
| 5 failed messages expire early | failed messages are kept for 1 day | - | **caught** | - |

## S3

```mermaid
flowchart LR
    n["New file"] --> c["Current version<br/>never deleted by a rule"]
    c -->|"file is replaced<br/>or deleted"| o["Old version"]
    o -->|"30 days"| ia["Cheaper storage"]
    ia -->|"90 days"| d["Deleted"]
    pub(["Public access"]) -.->|"blocked, 4 settings"| c
```

| Fault | What was changed | Static | Mocked | Offline plan |
|---|---|---|---|---|
| 1 public policy allowed | one of the four public access blocks is off | **caught** | **caught** | - |
| 2 versions not kept | versioning is off | - | **caught** | - |
| 3 current files are deleted | the rule deletes current files after 90 days | - | **caught** | - |
| 4 name rule too loose | capital letters are accepted | - | **caught** | - |
| 5 cheaper storage too early | move to STANDARD_IA after 10 days | - | - | - |

## About the results

28 December 2026, Terraform 1.17.3, AWS provider 6.75.0. All logs are in `results/services/`.

- [EXPECTED.md](EXPECTED.md) was written before the first run with faults: 110 of 114 predictions were right. Wrong were the three checks of API Gateway 4 (`terraform validate` knows the payload versions) and the static check of DynamoDB events 3 (TFLint sees the unused option).
- Lambda faults 5 and 6 were formatted again after the first run: `terraform fmt` had complained about the spaces, not about the mistake.
- "Static" is `fmt`, `validate`, TFLint and Trivy (high and critical findings). Some mistakes are found only because an option is no longer used.
- `s3/main.tf` turns off one Trivy rule, which asks for an own KMS key. S3 already encrypts with its own key.
