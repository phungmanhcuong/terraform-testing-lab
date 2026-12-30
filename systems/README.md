# Seven complete systems

[Back to the start](../README.md)

Each test puts something in at the start, and looks at **what comes out at the end**. 59 faults, no AWS login, no cost.

```mermaid
flowchart LR
    f["59 faults"] --> a["Static<br/><b>2</b>"]
    f --> b["Mocked<br/><b>44</b>"]
    f --> c["Offline plan<br/><b>5</b>"]
    f --> d["Simulated AWS,<br/>complete flow<br/><b>37</b>"]
    a & b & c & d --> e["Together<br/><b>59 of 59</b>"]
    d -.- o["<b>12</b> of them were found<br/>only by the complete flow"]
    classDef free fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    class a,b,c,d,e free
```

| System | Goes in | Must come out | Found |
|---|---|---|---|
| [Order events](#order-events) | an order on an event bus | the right queues, in the right shape, and the archive | 8 of 8 |
| [File intake](#file-intake) | a file in a bucket | one result file, and no loop | 9 of 9 |
| [Order saga](#order-saga) | an order for stock and money | confirmed, or everything undone | 8 of 8 |
| [Ordered payments](#ordered-payments) | payments, one of them twice | each one once, in order | 8 of 8 |
| [Tenants](#tenants) | a new customer | the others still have their data | 8 of 8 |
| [Release](#release) | a new version of a function | 10%, then all, then back | 8 of 8 |
| [Web platform](#web-platform) | a request from the internet | it reaches the table, and only on this way | 10 of 10 |

## Run it

| Command | What it does | Time |
|---|---|---|
| `./run-systems.sh good` | the seven good systems | about 3 minutes |
| `./run-systems.sh order-saga` | one system with its faults | about 1.5 minutes for this one |
| `LANES=16 ./run-systems.sh` | everything, 16 at a time | about 9 minutes |

Also needed: `uv` and the AWS CLI. Most of the time is waiting: the AWS provider waits 25 seconds after it creates a queue, also here.

## How a flow test works

```mermaid
sequenceDiagram
    participant T as terraform test
    participant S as Simulated AWS
    participant P as Probe (Python)
    T->>S: Create the system
    T->>P: Start, with the names from the outputs
    P->>S: Put something in at the start
    S->>S: Rules, queues, workflow steps run
    P->>S: Read what came out at the end
    P-->>T: What was found
    T->>T: Is it what we want?
```

- The probe gets its names **from the outputs** of the module. So a wrong output is found too.
- The assert compares the complete result, such as `ann-1,ann-2,ann-3`. So it also finds what is there **too much**.
- Every system also has mocked tests. They are faster, and say exactly which setting is wrong.

## What only the complete flow found

12 faults passed all other checks. They have a pattern: each setting is fine alone, but two parts do not fit together.

```mermaid
flowchart TD
    q{"12 faults that only<br/>the flow found"}
    q --> a["Two parts use<br/>different names"] --> a1["filter for .CSV<br/>app looks for another table<br/>order number read from the wrong place<br/>misspelled error name"]
    q --> b["Something goes to<br/>the wrong place"] --> b1["failed payments are mixed<br/>one reader gets nothing<br/>one bucket for all customers"]
    q --> c["The value is wrong,<br/>but allowed"] --> c1["1000 is reviewed too<br/>customer pays the quantity<br/>payment is wrapped"]
    q --> d["AWS works in<br/>another way"] --> d1["a second notification replaces the first<br/>no new version without publish"]
```

For most of them you can write a mocked test **afterwards**, when you know the fault. The flow test found them without knowing them.

## Order events

Five events are sent: a small, a large and an exactly-1000 order, a cancelled one, and one from a test system.

```mermaid
flowchart LR
    e(["5 events"]) --> b["Event bus"]
    b --> r1{"paid?"} -->|"3 orders"| q1["billing"]
    b --> r2{"paid, and something<br/>to send?"} -->|"2 orders"| q2["warehouse"]
    b --> r3{"paid, and<br/>above 1000?"} -->|"1 order"| q3["review"]
    b --> a[("Archive<br/>all 5")]
    r1 & r2 & r3 -.->|"cannot be delivered"| u["undelivered"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 test events count | events from `shop.test` are treated as real orders | - | **caught** | - | **caught** |
| 2 limit is off by one | an order of exactly 1000 is reviewed too | - | - | - | **caught** |
| 3 order number is empty | the new shape reads `$.id`, not `$.detail.id` | - | - | - | **caught** |
| 4 cancelled orders are sent | the warehouse also gets cancelled orders | - | **caught** | - | **caught** |
| 5 undelivered orders are lost | no queue for orders that cannot be delivered | - | **caught** | - | - |
| 6 any rule may send | queue policy without a condition | - | **caught** | - | - |
| 7 rule on wrong bus | the rules listen to the default bus | - | **caught** | - | **caught** |
| 8 archive is incomplete | the archive keeps paid orders only | - | **caught** | - | **caught** |

Fault 2 shows why the test sends an order of **exactly** 1000: without it, nobody sees the difference between `>` and `>=`.

## File intake

A worker counts the lines of each new CSV file. The probe plays the worker, with the settings from the outputs.

```mermaid
flowchart LR
    f(["in/a.csv"]) --> b[("Bucket")]
    b -->|"new, in/, .csv"| q["Queue"]
    q --> w["Worker"]
    w -->|"done already?"| t[("Table")]
    w -->|"out/a.csv"| b
    q -.->|"3 failed tries"| x["failed"]
    b -.-x|"a result must not<br/>start the worker again"| q
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 every folder counts | CSV files in all folders start the worker, also its own results | - | **caught** | - | **caught** |
| 2 ending in capitals | the filter looks for `.CSV` | - | - | - | **caught** |
| 3 results in the same folder | results go to `in/results/`: a loop | - | **caught** | **caught** | **caught** |
| 4 deleting is work | deleting a file also starts the worker | - | **caught** | - | **caught** |
| 5 second rule replaces first | a second notification resource; a bucket can have only one | - | - | - | **caught** |
| 6 worker cannot write | the policy names the folder, not the files in it | - | - | **caught** | - |
| 7 column has other name | the table column is `key`, the worker writes `file` | - | **caught** | - | **caught** |
| 8 file is done twice | a message comes back while the worker is still busy | - | **caught** | - | - |
| 9 broken file never leaves | no limit of tries | - | **caught** | - | - |

- Faults 1 and 3 make a loop: each result starts the worker again. Here the table of finished files stops it. Without such a table it would never end, and cost money.
- Fault 5: a bucket has only one notification setting. A second resource replaces the first, and Terraform reports no error.
- Fault 4 passed the flow test at first, because moto sends no message for a deleted file. Real AWS does, and now the simulator too.
- File names arrive encoded: a space comes as `+`. Moto also encodes the `/`, real AWS does not. The first version of the worker did not decode them and found no file.

## Order saga

The workflow changes two tables. The simulator carries out each step, so the test can count stock and money afterwards.

```mermaid
flowchart LR
    s(["Order"]) --> r["Register"] --> a["Take stock"] --> m["Take money"] --> c(["Confirmed"])
    r -->|"known already"| x(["Stopped"])
    a -->|"not enough"| n["Refuse"]
    m -->|"not enough"| b["Return stock"] --> n --> f(["Failed"])
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 stock does not come back | a failed payment does not return the stock | - | **caught** | n/a | **caught** |
| 2 stock below zero | stock is taken without a condition | - | **caught** | n/a | **caught** |
| 3 too little comes back | always one piece comes back | - | **caught** | n/a | **caught** |
| 4 order runs twice | the same order can be started again | - | **caught** | n/a | **caught** |
| 5 error name misspelled | the workflow waits for an error that does not exist | - | - | n/a | **caught** |
| 6 refused looks good | a refused order ends as a success | - | **caught** | n/a | **caught** |
| 7 quantity is the price | the customer pays the quantity, not the price | - | - | n/a | **caught** |
| 8 no time limit | the workflow can wait for a year | - | **caught** | n/a | - |

- The provider asks AWS to check the definition before it creates a workflow. Moto cannot do that; with the corrections the simulator can, and it uses the role of the workflow as AWS does.
- Fault 7 needs an order whose price and quantity differ. With 1 piece for 1 euro the test would pass.

## Ordered payments

Five payments of two customers, one of them sent twice. Then one that always fails.

```mermaid
flowchart LR
    p(["ann-1, bob-1, ann-2,<br/>ann-2, ann-3"]) --> t["Topic, keeps the order,<br/>drops repeated ones"]
    t --> l["ledger"] --> lo(["ann-1, ann-2, ann-3<br/>bob-1"])
    t --> m["mail"] --> mo(["the same"])
    l -.->|"3 failed tries"| lf["ledger-failed"]
    m -.->|"3 failed tries"| mf["mail-failed"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 duplicates get through | the topic does not recognise a repeated payment | - | **caught** | - | **caught** |
| 2 failed queue without order | the queue for failed payments is a normal one | - | **caught** | - | **caught** |
| 3 payment is wrapped | payments arrive inside an SNS envelope | - | - | - | **caught** |
| 4 one customer blocks all | order is kept for the whole queue, not for each customer | - | **caught** | - | - |
| 5 only one try | one short error puts a payment aside | - | **caught** | - | **caught** |
| 6 failed payments expire first | failed payments are kept for 1 day | - | **caught** | - | - |
| 7 failed payments are mixed | all readers use the same failed queue | - | - | - | **caught** |
| 8 one reader forgotten | the mail system gets nothing | - | - | - | **caught** |

Fault 2 is refused by AWS and by the simulator: a queue that keeps the order needs a failed queue that does the same.

## Tenants

Two customers write data. Then a third one comes, whose name sorts in between.

```mermaid
sequenceDiagram
    participant T as Test
    participant A as acme
    participant B as beta
    participant Z as zeta
    T->>A: Write acme
    T->>Z: Write zeta
    T->>B: Add beta
    T->>A: Read
    A-->>T: acme
    T->>B: Read
    B-->>T: nothing
    T->>Z: Read
    Z-->>T: zeta
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 customers are numbered | names use the position in the list, so a new customer moves the others | - | **caught** | **caught** | **caught** |
| 2 names are cut | only the first 4 letters of a customer are used | - | **caught** | - | - |
| 3 all tables open | a customer can read the tables of all | - | - | **caught** | - |
| 4 special wish ignored | everyone keeps files for 30 days | - | **caught** | - | - |
| 5 files go with the bucket | removing a customer deletes all files at once | - | **caught** | - | - |
| 6 name rule too loose | capital letters and `_` are accepted | - | **caught** | - | - |
| 7 one bucket for all | all customers share a bucket | - | - | - | **caught** |
| 8 files path missing | the policy names the bucket, not the files in it | - | - | **caught** | - |

- Fault 1: with numbers in the names, `beta` gets the old place of `zeta`, and Terraform tries to delete a bucket with files. AWS and the simulator refuse that.
- Fault 7 passes the mocked tests, because a mock invents a different ID for each bucket, also when the names are the same.

## Release

Four steps after each other, with the same state. After each step the test asks what a caller gets.

```mermaid
flowchart LR
    a["First release<br/><b>100% one</b>"] --> b["Try-out<br/><b>90% one, 10% two</b>"]
    b -->|"no errors"| c["For everyone<br/><b>100% two</b>"]
    c -->|"trouble"| d["Back again<br/><b>100% one</b>"]
    b -->|"alarm"| d
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 try out for everyone | the stable version is always the newest one | **caught** | **caught** | - | **caught** |
| 2 percent is not a share | 10 percent is sent as 10, not as 0.1 | - | **caught** | - | **caught** |
| 3 no version is made | the function is changed without a new version | - | - | - | **caught** |
| 4 caller may not use alias | the permission is for the function, not for the alias | - | **caught** | - | - |
| 5 alarm watches function only | the alarm does not look at the alias | - | **caught** | - | - |
| 6 alarm comes late | 100 errors before the alarm | - | **caught** | - | - |
| 7 try out too large | 90 percent is accepted as a try-out | - | **caught** | - | - |
| 8 share for old version | the 10 percent go to the stable version again | - | **caught** | - | **caught** |

Fault 3: without `publish = true` there is no version number, and the alias cannot point to anything.

## Web platform

No container is started. The probe reads the real settings and follows them step by step, as a request would go.

```mermaid
flowchart LR
    i(["Internet"]) -->|"80"| h["Redirect"] --> s
    i -->|"443"| s["Load balancer"]
    s -->|"8080, firewall open<br/>for the balancer only"| c["Container"]
    c -->|"name from TABLE"| t[("Table")]
    i -.-x|"no direct way"| c
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|
| 1 container on other port | the container opens port 80 | - | **caught** | - | **caught** |
| 2 firewall on other port | the containers accept port 80 only | - | **caught** | - | **caught** |
| 3 health page wrong | the health check asks for `/healthz` | - | **caught** | - | - |
| 4 http stays open | HTTP is answered without encryption | **caught** | **caught** | - | **caught** |
| 5 containers in public subnets | containers run in the public subnets | - | **caught** | - | **caught** |
| 6 containers open to everyone | everyone can reach the containers directly | - | **caught** | - | **caught** |
| 7 gap during release | old containers stop before the new ones work | - | **caught** | - | - |
| 8 last requests are cut | a container ends before its last requests | - | **caught** | - | - |
| 9 app looks for other table | the app gets a table name that does not exist | - | - | - | **caught** |
| 10 one container accepted | the rule for two containers is gone | - | **caught** | - | - |

- The network and the certificate of the test are made by `tests/network`.
- The network of the test has a way to the internet, a certificate and two roles. Without them real AWS refuses the load balancer and the containers.
- Trivy did not report fault 6 at high or critical: port 8080 is open to the world.

## About the results

28 December 2026, run again on 30 December 2026 with the corrected simulator. Terraform 1.17.3, AWS provider 6.75.0, moto 5.2.7. Logs: `results/systems/`. "n/a": this check is not possible here.

- [EXPECTED.md](EXPECTED.md) was written before the first run with faults. 224 of 228 predictions were right. Wrong: file intake 4 (the simulator sends nothing for deleted files), tenants 7 (the mock hides equal names), ordered payments 2 (the simulator does check it) and web platform 6 (Trivy is silent).
- For each caught fault, the error message was read, to see that it was caught for the right reason.
- **On 30 December 2026 all good systems and most faults also ran on real AWS.** The verdicts were the same as on the corrected simulator: [results](../fidelity/README.md).
- The probes play the worker and the reader. The real code of a worker needs its own tests.
