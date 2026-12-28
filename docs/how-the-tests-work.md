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
    tf --> m["Mocked"] --> mp["Invented provider<br/>accepts any valid type"]
    tf --> o["Offline plan"] --> rp["Real AWS provider<br/>with fake keys"]
    tf --> r["Real AWS"] --> rp2["Real AWS provider<br/>with your login"] --> aws[("AWS")]
    mp -.- x1["0 requests to AWS"]
    rp -.- x2["0 requests to AWS"]
```

The two zeros were measured from Terraform's debug log (`results/offline/requests.txt`).

| Kind | Command in the test | Good for | Cannot see |
|---|---|---|---|
| Mocked | `mock_provider "aws" {}` | defaults, options, input rules, outputs | whether AWS or its provider accepts the settings |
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

## Where each fault is caught

```mermaid
flowchart LR
    f1["1 Protection off<br/>by default"] --> M
    f3["3 Recovery never on"] --> M
    f4["4 Name rule too loose"] --> M
    f2["2 Plain table<br/>gets an index"] --> M & A
    f5["5 Policy ARN too wide"] --> M & A
    f6["6 Output is fixed"] --> M & A
    f7["7 Index column<br/>not declared"] --> O & A
    M["Mocked tests"]
    A["Real AWS"]
    O["Offline plan"]
    classDef check fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    class M,O,A check
```

| Fault | What was changed | Why the others miss it |
|---|---|---|
| 1 | `deletion_protection` default is `false` | AWS accepts it, and the real test sets the value itself |
| 2 | the index is always added | the offline plan only tries `orders_shape = true` |
| 3 | recovery is always off | AWS accepts it |
| 4 | the name rule only checks the length | AWS allows capital letters |
| 5 | `index_arn` is `*` | a plan does not check outputs |
| 6 | the `name` output is a fixed text | a plan does not check outputs |
| 7 | the `status` column is missing | the mocked provider does not know this AWS rule |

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
