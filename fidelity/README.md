# Is the simulator like real AWS?

[Back to the start](../README.md)

The tests of this lab use a simulated AWS: [moto](https://github.com/getmoto/moto) with the corrections in [`simulator/`](../simulator). Here the same requests went to **real AWS** once, every answer was recorded, and the tests compare each value.

```mermaid
flowchart LR
    t["Tests of the lab:<br/>Terraform and probes"] --> p["Recorder"] --> a["Real AWS"]
    p --> r[("Recordings<br/>in Git")]
    r -->|"same requests"| s["Simulator"]
    r -->|"answers of AWS"| c{"Every value<br/>the same?"}
    s -->|"answers"| c
    classDef free fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef paid fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class r,s,c free
    class a,p,t paid
```

Share of all values that are the same as on real AWS, 30 December 2026:

| Recordings | Flows | moto alone | First look | Now | Requests with every value the same, now |
|---|---|---|---|---|---|
| Seen: good versions | 16 | 68.3% | - | 99.8% | 1,274 of 1,276 |
| Refused: tests before they were corrected | 7 | 74.5% | - | 100.0% | 268 of 268 |
| **Held back A** | 31 | 77.2% | **98.8%** | 99.6% | 2,356 of 2,367 |
| **Held back B** | 40 | 56.7% | **98.5%** | 99.6% | 3,044 of 3,060 |
| **Held back C** | 65 | 63.1% | **98.2%** | 99.7% | 5,048 of 5,073 |

**The verdict of the tests is the same for all 152 good versions and faults that ran on both sides** (`results/fidelity/verdicts.csv`; before the corrections 147).

So: more than 99% for everything that was recorded, and about 98 to 99% for a flow that the simulator has not seen before.

- **Seen, refused:** these recordings were used to find and correct differences. A high number is no surprise.
- **Held back A, B, C:** faults chosen by a fixed rule (A and B: odd numbers, C: even numbers). The simulator was committed first (A: `af74d43`, B: `0362669`, C: `d68409d`), then each set was scored **once**, before anybody looked at it. This first look is the fair number. After it, the differences were corrected too.
- The held-back faults are variations of the 16 flows, so they are new, but not strangers. The first looks were measured again at the end, all with the same, final comparison: the first version of it did not see headers such as `ETag`, and took requests about parallel runs into account.
- The numbers count for the requests that this lab sends to these 22 services. **They say nothing about other services or other requests.**

## Run it

| Command | What it does | Time | Cost |
|---|---|---|---|
| `./run-fidelity.sh` | all 330 tests, from the recordings, no AWS login | about 1 minute | none |
| `SIMULATOR=<folder of an older simulator/> work/sim/bin/python fidelity/score.py like-aws held-back-c` | a first look again: `git archive d68409d simulator` gives the version of that time | seconds | none |
| `work/sim/bin/python fidelity/score.py plain seen` | the same comparison for moto without corrections | seconds | none |
| `work/sim/bin/python fidelity/score.py like-aws seen kms --all` | one flow, with every difference | seconds | none |
| `fidelity/record.sh 1a2b3c4d kms ec2:3` | records flows (and faults) on **real AWS** and deletes everything after | 1 to 7 minutes each | cents |

## What is compared

| Kind of value | Rule |
|---|---|
| status, error code, error text, names, settings, numbers | exactly the same |
| IDs that AWS makes up, such as `vpc-0a1b...` | same form, **and** the same one must stay the same one in all later answers |
| times, request numbers, encrypted texts | there on both sides, same form |
| lists | the entries in any order, because AWS has none |
| messages in a queue | one by one, in any portions; none missing, none too many |

Not compared, but counted: of 20,903 recorded requests, 12,045 are compared. 5,633 were the same question again with the same answer, 3,056 were answers of a moment (such as "creating", when "ready" came later without another change), and 169 times AWS was busy.

The tests test themselves too: changed answers in a recording must be found, and moto without corrections must fail.

## What real AWS showed

**The good versions first.** Before this, all 16 flows passed on the simulator. On real AWS, 9 of them failed at first:

| Flow | What real AWS said | What was wrong |
|---|---|---|
| kms | nobody may store a file: `AccessDenied` for `kms:GenerateDataKey` | **the module.** S3 asks for the key with the name of the bucket, not with the name of the app. Now there is a statement for it. |
| kms, access, cloudtrail, order-saga | roles, keys and topics do not exist | the test: it used names of things that nobody had made |
| web-platform, cloudfront | the certificate is not confirmed, the firewall does not exist | the test |
| fan-out | the second message is missing | the test: AWS hands out messages in portions, so read until the queue is empty |
| order-events | the archive holds 0 events | the test: AWS counts them much later |
| ec2 | 3 servers instead of 2 | the test: a replaced server stays in the list for up to a minute |

The module and the tests are corrected. Now the same test files pass on both sides, except for what is listed under [Limits](#limits).

**Then the faults.** Real AWS refuses these, moto accepted them:

| Fault | Answer of real AWS, and now of the simulator |
|---|---|
| web platform 1: container on another port | `The container app did not have a container port 8080 defined.` |
| release 1: alias points to the same version twice | `Function version 2 is already included in routing configuration.` |
| tenants 7: one bucket for all | `BucketAlreadyOwnedByYou` |
| CloudTrail 5: slash is missing | `One or more DataResources.Values values are invalid.` |
| two regions 1 and 2: setting sent to another region | `PermanentRedirect` |
| EC2 16: size for another processor | `The architecture 'arm64' of the specified instance type does not match the architecture 'x86_64' of the specified AMI.` |
| upgrade 1: table renamed only | `Table already exists`: the name of a deleted table stays taken for 4 to 8 seconds |

## What the corrections do

| File in `simulator/corrections/` | Corrects |
|---|---|
| `iam.py`, `kms.py`, `../people.py` | names in policies must exist; the policy of a key is enforced; a key that is off or deleted stops S3 too |
| `s3.py`, `s3_keys.py` | encryption, checksums, region of a bucket, old versions when a bucket is deleted |
| `dynamodb.py` | creating and deleting takes time; copies in other regions, with the same items |
| `messages.py` | a queue only takes messages that its policy allows; the form of S3 events and SNS messages |
| `workflow.py` | definitions are checked, the role is used, an execution tells how it ended |
| `servers.py`, `containers.py` | disks, spreading over zones, replacing servers, load balancers, container services |
| `lambda_.py`, `watching.py`, `website.py` | states and versions of functions; alarms, logs and trails; CloudFront |

Each correction is a rule for all names, no stored answer. `simulator/layer.py` shows how to add one.

## Limits

- **Left out on real AWS:** NAT gateways (cost per hour) and the own address of CloudFront (needs a confirmed domain). See `changes/`.
- **Time is only roughly right.** Real AWS needs 15 to more than 70 seconds before it checks a new alarm, and 22 to 58 seconds to end a server. The simulator uses one fixed value. Most of the remaining differences come from this.
- **The caller is an administrator.** Policies of keys, queues and workflow roles are checked, but not the rights of the login that runs Terraform.
- **Images:** the simulator knows only a part of the catalogue of machine images, and its files in buckets are not copied to another region.
- The recordings are from 30 December 2026, Terraform 1.17.3, AWS provider 6.75.0, moto 5.2.7. AWS changes: record again after an upgrade.
- AWS keeps deleted KMS keys for 7 to 30 days before they are gone. That is free.
- Account numbers, names, addresses and owner IDs were replaced. `111122223333` is AWS's example number.

Predictions, written before the first real run: [EXPECTED.md](EXPECTED.md).
