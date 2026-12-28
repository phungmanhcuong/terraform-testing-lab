# How the tests work

[Back to the start](../README.md)

## The module under test

`module/main.tf` makes one DynamoDB table. One option, `orders_shape`, adds the extra parts.

```mermaid
flowchart LR
    n["<code>name</code><br/>3 to 63 characters:<br/>a-z, 0-9, dashes"] --> t
    d["<code>deletion_protection</code><br/>default: true"] --> t
    o["<code>orders_shape</code><br/>default: false"] --> t
    t[("DynamoDB table")]
    o -.->|"only when true"| x["Index <code>status-index</code><br/>Stream<br/>Point-in-time recovery"]
    x -.-> t
    t --> on["output <code>name</code>"]
    t --> oi["output <code>index_arn</code><br/>for IAM policies"]
```

## What each kind of test talks to

```mermaid
flowchart LR
    tf["terraform test"]
    tf --> m["Mocked"] --> mp["Invented answers,<br/>simple provider rules"]
    tf --> o["Offline plan"] --> rp["Real AWS provider<br/>with fake keys"]
    tf --> r["Real AWS"] --> rp2["Real AWS provider<br/>with your login"] --> aws[("AWS")]
    mp -.- x1["0 requests to AWS"]
    rp -.- x2["0 requests to AWS"]
```

The two zeros were measured from Terraform's debug log (`results/offline/requests.txt`).

| Kind | Command in the test | Good for | Cannot see |
|---|---|---|---|
| Mocked | `mock_provider "aws" {}` | defaults, options, input rules, outputs | rules between settings that the provider checks in a real plan (7, 12), and everything AWS decides |
| Offline plan | `command = plan`, fake keys | settings that do not fit together | anything AWS decides; data sources that call AWS fail here |
| Real AWS | `command = apply` | creation, permissions, real use | a wrong default that AWS accepts |

## One test on real AWS

The test uses the table, and does not only create it.

```mermaid
sequenceDiagram
    participant T as terraform test
    participant D as DynamoDB
    T->>D: Create the orders table
    D-->>T: Name and ARN
    Note over T: Check: is the output a DynamoDB ARN?
    T->>D: Write item order-1
    T->>D: Query through status-index
    D-->>T: order-1
    Note over T: Check: was the item found?
    T->>D: Create a plain table
    D-->>T: Created
    T->>D: Delete everything, also after a failed check
```

**Deletion protection stops this clean-up.** The real test therefore sets `deletion_protection = false`. `aws/protected.tftest.hcl` leaves it on to show the problem: the test passes, the deletion fails, and the table stays until `run-aws.sh` removes it.

## Where each fault is caught first

Follow the checks from cheap to expensive. Each fault is shown at the first check that finds it.

```mermaid
flowchart TD
    S["<b>Static checks</b><br/>validate, TFLint, Trivy"] --> M["<b>Mocked tests, first set</b><br/>defaults, options, outputs"]
    M --> O["<b>Offline plan</b><br/>real provider, fake keys"]
    O --> M2["<b>Mocked tests, second set</b><br/>both directions, edges, later change"]
    M2 --> A["<b>Real AWS</b><br/>create and use"]
    S -.- s1["8 billing value wrong<br/>9 option not used<br/>10 reference has a typo<br/>16 protection option ignored"]
    M -.- m1["1 protection off by default<br/>2 plain table gets an index<br/>3 recovery never on<br/>4 name rule too loose<br/>5 policy ARN too wide<br/>6 output is fixed<br/>13 index name changed<br/>21 policy ARN without index<br/>23 plain table gets a stream"]
    O -.- o1["7 index column not declared<br/>12 main key not declared"]
    M2 -.- m3["17 stream never on<br/>18 stream without old values<br/>19 index copies everything<br/>20 name limit too long<br/>22 later change ignored"]
    A -.- a1["11 capacity missing<br/>14 index uses another column<br/>15 index column is a number"]
    classDef check fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef paid fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class S,M,O,M2 check
    class A paid
```

### Faults 1 to 7

| Fault | What was changed | Why some checks miss it |
|---|---|---|
| 1 | `deletion_protection` default is `false` | AWS accepts it, and the real test sets the value itself |
| 2 | the index is always added | the offline plan only tries `orders_shape = true` |
| 3 | recovery is always off | AWS accepts it |
| 4 | the name rule only checks the length | AWS allows capital letters |
| 5 | `index_arn` is `*` | the offline plan has no check of the output |
| 6 | the `name` output is a fixed text | the offline plan has no check of the output |
| 7 | the `status` column is missing | the mocked provider does not know this rule |

### Faults 8 to 23

| Fault | What was changed | What the result shows |
|---|---|---|
| 8 | billing mode `ON_DEMAND`, which does not exist | `terraform validate` knows the allowed values |
| 9 | an option that nothing uses | only TFLint sees it; everything still works |
| 10 | an output points to a resource that does not exist | `terraform validate` is enough |
| 11 | `PROVISIONED` without any capacity | the provider checks it only when it creates the table |
| 12 | the table's key is a column that is not declared | the offline plan sees it, mocked tests do not |
| 13 | the index has another name | the test must name the index, or use it |
| 14 | the index is built on another column | the table is created, but the query fails |
| 15 | the index column is a number, the items have text | the table is created, but writing an item fails |
| 16 | protection is always on | on AWS the test's clean-up fails |
| 17 | the stream is always off | AWS accepts it: needs a test that states the wanted value |
| 18 | the stream has only the new values | the same |
| 19 | the index copies all columns | the same; it works, but costs more |
| 20 | the name rule allows 100 characters | test the edges: 63 is accepted, 64 is refused |
| 21 | `index_arn` has no `/index/*` | a real ARN, so a loose check on AWS accepts it |
| 22 | later changes of recovery are ignored | new tables are right: needs a test of a second change |
| 23 | the stream is on, without a type | caught as soon as a test plans the plain table |

## Testing a later change

Most tests look at a new table. Fault 22 is only wrong for a table that already exists, so the test needs two steps:

```mermaid
sequenceDiagram
    participant T as terraform test
    participant S as Test state (mocked)
    T->>S: Step 1, apply: plain table
    S-->>T: Table exists, recovery off
    T->>S: Step 2, plan: orders_shape = true
    alt good module
        S-->>T: Recovery will be turned on
    else fault 22
        S-->>T: Recovery stays off, test fails
    end
```

## Why fault 5 matters

The IAM policy simulator shows what a policy with this ARN opens (`results/aws-all/policy.txt`):

```mermaid
flowchart LR
    subgraph right ["Right ARN: orders/index/*"]
        p1["Policy"] -->|allowed| a1["orders, index"]
        p1 -. denied .-> b1["orders, table"]
        p1 -. denied .-> c1["payments, table and index"]
    end
    subgraph wrong ["Faulty ARN: *"]
        p2["Policy"] -->|allowed| a2["orders, index"]
        p2 -->|allowed| b2["orders, table"]
        p2 -->|allowed| c2["payments, table and index"]
    end
```

## A test that proves nothing

A test must state the value you want. If it repeats the code, it passes when the code is wrong:

```hcl
# Weak: still passes with fault 1
condition = aws_dynamodb_table.this.deletion_protection_enabled == var.deletion_protection

# Good: fails with fault 1
condition = aws_dynamodb_table.this.deletion_protection_enabled
```

The weak version is in `faults/weak-test.tftest.hcl`. To check your own tests, break the code on purpose and see that a test fails.
