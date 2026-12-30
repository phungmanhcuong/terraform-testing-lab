# Seven complex scenarios

[Back to the start](../README.md)

Here several resources work together, or change over time. 45 faults, four checks without AWS, and a double check on **real AWS with the AWS CLI**.

```mermaid
flowchart LR
    f["45 faults"] --> a["Static<br/><b>3</b>"]
    f --> b["Mocked<br/><b>36</b>"]
    f --> c["Offline plan<br/><b>7</b>"]
    f --> d["Simulated AWS<br/><b>11</b>"]
    a & b & c & d --> e["Together<br/><b>45 of 45</b>"]
    e -.-> r["Double check on real AWS<br/>21 faults tried, 14 seen"]
    classDef free fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef paid fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class a,b,c,d,e free
    class r paid
```

| Scenario | Question | Best check |
|---|---|---|
| [Fan-out](#fan-out) | Does each queue get the right messages? | mocked, simulated |
| [Upgrade](#upgrade) | Is the data still there after the new version? | **simulated** |
| [Network](#network) | Who can reach whom? | mocked |
| [Access](#access) | Can the role do only what it needs? | **offline plan** |
| [Workflow](#workflow) | Does every error end in the right place? | mocked, AWS validator |
| [Environments](#environments) | Do defaults, changes and rules fit together? | mocked |
| [Two regions](#two-regions) | Is there a complete copy? | mocked, real AWS |

## Run it

| Command | What it does | Time | Cost |
|---|---|---|---|
| `./run-scenarios.sh` | good versions and 45 faults, no AWS login | about 5 minutes | none |
| `./run-scenarios.sh upgrade` | one scenario | 1 to 3 minutes | none |
| `./run-locks.sh` | which lock keeps the data in a table, on the simulated AWS | about 1 minute | none |
| `./run-aws-cli.sh read` | asks AWS to check definitions, policies and sizes; creates nothing | about 1.5 minutes | none |
| `./run-aws-cli.sh live` | real topics, queues, tables, buckets and an empty network, then deletes them; one part: `live upgrade` | about 9 minutes, one part 1 to 5 | estimated under US$0.01 |

Also needed: `uv` and the AWS CLI. The simulator is [moto](https://github.com/getmoto/moto) 5.2.7 with corrections, compared with real AWS value by value: [Is the simulator like real AWS?](../fidelity/README.md) The script puts it into `work/`.

## A fifth kind of check: simulated AWS

```mermaid
flowchart LR
    t["terraform test"] --> p["Real AWS provider<br/>with fake keys"] -->|"requests"| m["Simulator<br/>on this computer"]
    c["AWS CLI in the test:<br/>send, write, read"] --> m
    m -.- n["New for each fault,<br/>thrown away after it"]
```

It creates resources and **uses** them, for free. So it sees what a plan cannot: lost data, wrong messages, overlapping ranges.

| Where the simulator and real AWS both ran | |
|---|---|
| Same answer | 12 of 12 faults |
| Before the corrections | 11 of 12: a forgotten region was accepted, real AWS refuses it |

The simulator still does not check the rights of the login that runs Terraform, and does not copy files between buckets. What else it cannot do: [Limits](../fidelity/README.md#limits).

## Fan-out

```mermaid
flowchart LR
    s(["order_paid<br/>product_changed"]) --> t["SNS topic"]
    t -->|"type = order_paid"| b["Queue billing"]
    t -->|"both types"| q["Queue search"]
    b -.->|"3 failed tries"| bf["billing-failed"]
    q -.->|"3 failed tries"| qf["search-failed"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 type misspelled | the filter looks at `kind`, the messages have `type` | - | **caught** | - | **caught** | **caught** |
| 2 any topic may send | queue policy without a condition | - | **caught** | - | - | - |
| 3 all go to one queue | every subscription goes to the first queue | - | **caught** | - | **caught** | **caught** |
| 4 message is wrapped | the message arrives inside an SNS envelope | - | **caught** | - | **caught** | **caught** |
| 5 failed messages are mixed | all queues share one queue for failed messages | - | **caught** | - | - | - |

Faults 2 and 5 still deliver every message. Only a test of the settings finds them.

With fault 3 the search queue stayed empty in both real runs, but billing got two messages in one run and one message in the other. So check what must **not** be missing, not the exact number.

## Upgrade

The table and two buckets exist and hold data. Version 2 has better names in the code.

```mermaid
sequenceDiagram
    participant T as Test
    participant A as Simulated or real AWS
    T->>A: Apply version 1
    T->>A: Write an order and an invoice
    T->>A: Apply version 2, same state
    T->>A: Read the order and the invoice
    alt moved blocks are right
        A-->>T: Both are there
    else a fault
        A-->>T: Lost, or the upgrade stops halfway
    end
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 table renamed only | new name in the code, but no `moved` block | - | **caught** | - | **caught** | **caught** |
| 2 buckets swapped | the `moved` blocks mix up two buckets | - | **caught** | - | **caught** | **caught** |
| 3 key renamed | the key column has a new name; AWS can only make a new table | - | - | - | **caught** | **caught** |
| 4 bucket names changed | new bucket names; AWS can only make new buckets | - | - | - | **caught** | **caught** |
| 5 recovery lost | recovery is turned off by the upgrade | - | **caught** | - | - | - |

What happened on real AWS (`results/aws-cli/upgrade.txt`):

| Fault | Result |
|---|---|
| 1 | the old table was deleted, the new one failed with "table already exists": **the order is lost** |
| 2 and 4 | AWS refused to delete a bucket with files, so the upgrade stopped halfway; the data is still there |
| 3 | no error at all, but a new empty table: **the order is lost** |
| 5 | no error, data is there, recovery is off |

- Without the corrections, the simulator got stuck at fault 1. Now it says the same as AWS: the name of a deleted table stays taken for some seconds.
- Mocked tests do not know that AWS replaces a table when its key changes. That is why they miss faults 3 and 4.

### Which lock keeps the data?

`./run-locks.sh` puts an order into a table, then changes the key or the name in the code, without a `moved` block.

```mermaid
flowchart LR
    k["New key"] --> p1{"prevent_destroy?"}
    p1 -->|yes| s1["The plan stops"]
    p1 -->|no| d{"Deletion protection?"}
    n["New name in the code"] -->|"the old block is gone,<br/>and prevent_destroy with it"| d
    d -->|yes| s2["AWS refuses to delete"]
    d -->|no| x["The order is lost"]
    classDef good fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef bad fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class s1,s2 good
    class x bad
```

| Lock | New key | New name, no `moved` |
|---|---|---|
| none | **lost** | **lost** |
| `deletion_protection_enabled` | kept, stops at apply | kept, stops at apply |
| `prevent_destroy` | kept, stops at plan | **lost** |
| both | kept, stops at plan | kept, stops at apply |

So use deletion protection in production, and add `prevent_destroy` if the plan should stop early.

Measured on the simulated AWS only (`results/locks.csv`). No prediction was written before this test. On real AWS, an earlier test in this lab showed that a table with deletion protection cannot be deleted.

## Network

```mermaid
flowchart TD
    w(["Internet"]) -->|"443"| web["web"]
    web -->|"8080"| app["app"]
    app -->|"5432"| db[("database")]
    subgraph za ["Zone a (b and c are the same)"]
        pub["Public subnet"] --- nat["NAT gateway"]
        pri["Private subnet"] -->|"way out"| nat
    end
    nat --> w
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 ranges overlap | the first private range is also the last public one | - | **caught** | - | **caught** | **caught** |
| 2 private uses internet gateway | private subnets go directly to the internet | - | **caught** | - | - | n/a |
| 3 nat in private subnet | the NAT gateway has no way out | - | **caught** | - | - | n/a |
| 4 one nat for all | zones b and c depend on zone a | - | **caught** | - | - | n/a |
| 5 database open to network | everything in the network reaches the database | - | **caught** | - | - | n/a |
| 6 private in one zone | all private subnets are in zone a | - | **caught** | - | - | n/a |
| 7 ssh open to everyone | a new rule opens SSH to the world | **caught** | - | - | - | n/a |
| 8 range rule too loose | very small networks are accepted | - | **caught** | - | - | n/a |

The simulator accepts faults 2 to 8, also a network that has no way out. On real AWS only the overlap was tried, because NAT gateways cost money per hour.

## Access

```mermaid
flowchart LR
    tool["Role of the tool<br/>other account"] -->|"with the agreed external ID"| r["Deploy role"]
    lim["Permissions boundary"] -.->|"upper limit"| r
    r --> f["Read and write<br/>shop-files/*"]
    r --> l["Update functions<br/>shop-*"]
    r --> p["Pass one role,<br/>to Lambda only"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 external id not checked | the role can be used without the agreed text | **caught** | - | **caught** | - | n/a |
| 2 whole account trusted | every role of the other account is trusted | - | - | **caught** | - | n/a |
| 3 condition turned around | only a wrong text is accepted | - | - | **caught** | - | n/a |
| 4 any role can be passed | `iam:PassRole` for every role | - | - | **caught** | - | **caught** |
| 5 files path missing | the policy names the bucket, not the files in it | - | - | **caught** | - | **caught** |
| 6 everything except iam | `NotAction` allows everything else | - | - | **caught** | - | - |
| 7 limit forgotten | no permissions boundary | **caught** | **caught** | - | - | n/a |

- **Mocked tests cannot do this:** a mock does not build the policy text. The offline plan does, and it needs no login.
- AWS Access Analyzer reported nothing for any of these faults. They are valid policies, only wrong ones.
- The policy simulator of AWS shows the effect: with fault 4 the tool can pass an admin role, with fault 5 it cannot read a file.
- Fault 6 allows every action except IAM, but only on the functions `shop-*`, because the statement still names them. My question to AWS (delete a table) was denied, so real AWS did not show this fault.

## Workflow

```mermaid
stateDiagram-v2
    [*] --> Reserve
    Reserve --> Pay
    Pay --> Ship: paid
    Pay --> Undo: any error
    Ship --> [*]
    Undo --> OrderFailed
    OrderFailed --> [*]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 next step misspelled | after Pay comes a step that does not exist | - | **caught** | n/a | n/a | **caught** |
| 2 error not handled | a failed payment ends the workflow; the reservation stays | - | **caught** | n/a | n/a | **caught** |
| 3 failed order looks good | after Undo the workflow ends as a success | - | **caught** | n/a | n/a | **caught** |
| 4 no time limit | the payment step can wait for a year | - | **caught** | n/a | n/a | - |
| 5 payment done twice | the payment is repeated after every error | - | **caught** | n/a | n/a | - |
| 6 express workflow | steps can run more than once | - | **caught** | n/a | n/a | - |

- The provider asks AWS to check the definition during the plan. So an offline plan and the simulator are not possible here.
- `aws stepfunctions validate-state-machine-definition` is free, creates nothing, and also finds steps that are never reached.
- The mocked tests read the definition as data and follow every `Next`. They also find what is valid but wrong: no time limit, a payment done twice.

## Environments

```mermaid
flowchart LR
    d["Defaults of<br/>development or production"] --> m["merge"]
    c["Changes of the user"] -->|"without empty values"| m
    m -->|"changes win"| s["Settings"] --> db[("Database")]
    c --> r{"Rule: production keeps<br/>7 days of backups or more"}
    r -->|no| x["Refused"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 change is ignored | the defaults win over the change | - | **caught** | - | n/a | n/a |
| 2 empty values win | values that were not given replace the defaults | - | **caught** | **caught** | n/a | n/a |
| 3 production has no standby | no second database in production | - | **caught** | - | n/a | n/a |
| 4 no backups accepted | the rule for backups is gone | - | **caught** | - | n/a | n/a |
| 5 password in state | the password is in the code and in the state | - | **caught** | - | n/a | n/a |
| 6 production can be deleted | no deletion protection | - | **caught** | - | n/a | n/a |
| 7 unknown environment accepted | the rule for the environment name is gone | - | **caught** | - | n/a | n/a |

No database was created. The AWS CLI confirmed that AWS offers both sizes with PostgreSQL 17 and a standby.

## Two regions

```mermaid
flowchart LR
    subgraph m ["Main region"]
        b1[("Bucket main<br/>with versions")]
        t1[("Table")]
    end
    subgraph c ["Copy region"]
        b2[("Bucket copy<br/>with versions")]
        t2[("Table copy<br/>with recovery")]
    end
    b1 -->|"new files and deletions"| b2
    t1 <-->|"both ways"| t2
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS |
|---|---|---|---|---|---|---|
| 1 copy in the same region | both buckets are in the main region | - | **caught** | - | **caught** | **caught** |
| 2 region forgotten once | the versioning setting is sent to the default region | - | **caught** | - | **caught** | **caught** |
| 3 main has no versions | copying needs versions on both sides | - | **caught** | - | **caught** | n/a |
| 4 deleted files stay | deleted files stay in the copy | - | **caught** | - | - | n/a |
| 5 copying is off | the rule exists, but is off | - | **caught** | - | - | n/a |
| 6 table copy without recovery | the copy of the table cannot be restored | - | **caught** | - | - | n/a |
| 7 same region accepted | the rule for two regions is gone | - | **caught** | - | - | n/a |

**Fault 2 passed all four checks at first,** also the simulator, which had no corrections then. Real AWS refused it: the setting went to the default region, where the bucket does not exist. After that, a mocked test was added that compares the region of each setting with the region of its bucket.

## About the results

28 December 2026, with the simulated AWS run again on 30 December 2026. Terraform 1.17.3, AWS provider 6.75.0. Logs: `results/scenarios/` and `results/aws-cli/`. "n/a": this check was not possible or was not run.

- [EXPECTED.md](EXPECTED.md) was written before the runs. 3 of 161 predictions for the checks without AWS were wrong: environments 2 (the offline plan sees it), environments 6 (Trivy did not report it) and two regions 1 (the simulator accepted it then). Two regions 2 was right at first, and changed with the new test.
- Wrong about real AWS: the workflow validator finds three faults, not one; the policy simulator did not show access fault 6; and S3 accepts moving old versions to cheaper storage after 10 days.
- On 30 December 2026 the good versions and most faults of fan-out, upgrade, network, access and two regions also ran on real AWS: [results](../fidelity/README.md). Not run there: NAT gateways, the database, and the workflow itself.
