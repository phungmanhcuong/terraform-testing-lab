# Terraform in GitLab CI with a limited runner and hand-made IAM roles

[Back to the start](../README.md)

Shows which check finds which mistake when the pipeline's AWS role is limited, and the IAM roles were made before Terraform and are given to it as fixed ARNs.

```mermaid
flowchart LR
    admin(["AWS admin"]) -->|"<code>bootstrap.sh</code><br/>makes the roles by hand"| roles["IAM roles"]
    roles -->|"ARN as a<br/>fixed value"| tf["Terraform<br/>in the pipeline"]
    tf -->|creates| fn["Lambda function"]
    tf -->|creates| db[("DynamoDB table")]
    tf -->|creates| lg["Log group"]
    roles -.->|"the function<br/>runs with it"| fn
    fn -->|"writes 1 item"| db
```

Terraform here creates **no IAM**.

## Main result

Let the runner **read and simulate** the roles it passes. Mistakes in a role then show in the plan, with a clear message, before anything is created.

| A role that trusts the wrong service | Stopped at | Time |
|---|---|---|
| Runner `fixed`: may only pass the roles | apply | **666 s** |
| Runner `reader`: may also read and simulate them | plan | **20 s** |

## Set up

This folder is a complete GitLab project: copy its content, with the hidden files, to the root of your own GitLab project. The AWS account must already have `gitlab.com` as an OpenID Connect provider.

```mermaid
flowchart LR
    a["1. AWS admin<br/><code>bootstrap.sh</code>"] --> b["2. GitLab<br/>set 3 CI variables"]
    b --> c["3. Pipeline<br/>on <code>main</code>"]
    c --> d["4. AWS admin<br/><code>remove.sh</code>"]
```

1. `./bootstrap.sh <project path> <project id>` makes six roles named `tftest-ci-...`.
2. Set the CI variables `AWS_ACCOUNT_ID`, `RUNNER_FIXED_ROLE_ARN` and `RUNNER_READER_ROLE_ARN` as protected and masked.
3. Run the pipeline on the protected branch `main`. Without the variables, only the checks that need no AWS run.
4. `./remove.sh` removes the roles, and every function, table and log group named `tftest-ci-`.

## The pipeline

```mermaid
flowchart TD
    subgraph check ["check: every branch, no AWS"]
        f["format-and-validate"]
        l["lint"]
        s["security"]
        m["mocked-tests"]
    end
    subgraph limits ["limits: main only"]
        r1["runner-is-limited<br/>fixed"]
        r2["runner-is-limited<br/>reader"]
    end
    subgraph aws ["aws: main only"]
        c1["cases<br/>fixed"]
        c2["cases<br/>reader"]
    end
    subgraph clean ["clean: main only"]
        k["clean<br/>runs after a failure too"]
    end
    check --> limits --> aws --> clean
```

| Variable | Effect |
|---|---|
| `CASES=0-3` | runs only some cases |
| `DRIFT=true` | expects that someone has removed the table access from `tftest-ci-lambda-good` |
| `TRUST_TEST_ROLE_ARN` | on another branch: checks that AWS refuses the sign-in |

## Signing in without AWS keys

```mermaid
sequenceDiagram
    participant J as GitLab job
    participant S as AWS STS
    participant A as AWS services
    Note over J: GitLab gives the job a signed token
    J->>S: Token and the runner role's ARN
    Note over S: Checks project, main branch,<br/>protected branch, GitLab-hosted runner
    alt every check is right
        S-->>J: Short-lived login
        J->>A: Plan, apply, test, delete
    else for example, another branch
        S-->>J: Not authorized
    end
```

## What the runner may do

```mermaid
flowchart LR
    r["Runner role"]
    r -->|allowed| own["Functions, tables and logs<br/>named <code>tftest-ci-...</code>"]
    r -->|"allowed, to Lambda only"| pass["Pass 3 named roles"]
    r -->|"<b>reader</b> only"| read["Read and simulate<br/>the hand-made roles"]
    r -. refused .-> iam["Create or change roles,<br/>also its own"]
    r -. refused .-> other["Pass or become<br/>any other role"]
    r -. refused .-> name["Tables with<br/>another name"]
    classDef yes fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef no fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class own,pass,read yes
    class iam,other,name no
```

`scripts/limits.sh` tries each refused action, and is green only when AWS refuses it.

## Where each mistake stops

Each case goes through the same five steps and stops at the first one that fails.

**Runner `fixed`**

```mermaid
flowchart LR
    m["mocked"] --> o["offline<br/>plan"] --> p["plan on<br/>AWS"] --> a["apply"] --> u["use"] --> ok(["works"])
    m -.- m1["1 not a role ARN"]
    p -.- p1["7 code looks<br/>the role up"]
    a -.- a1["2 role does not exist<br/>3 wrong trust<br/>4 may not pass the role<br/>6 code creates a role"]
    u -.- u1["5 no table access"]
    ok -.- k1["0 good role"]
    classDef bad fill:#fde3cf,stroke:#b34700,color:#3d1a00
    classDef good fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    class m1,p1,a1,u1 bad
    class k1 good
```

**Runner `reader`**: cases 2, 3 and 5 move forward to the plan, and case 7 works.

```mermaid
flowchart LR
    m["mocked"] --> o["offline<br/>plan"] --> p["plan on<br/>AWS"] --> a["apply"] --> u["use"] --> ok(["works"])
    m -.- m1["1 not a role ARN"]
    p -.- p1["2 role does not exist<br/>3 wrong trust<br/>5 no table access"]
    a -.- a1["4 may not pass the role<br/>6 code creates a role"]
    ok -.- k1["0 good role<br/>7 code looks<br/>the role up"]
    classDef bad fill:#fde3cf,stroke:#b34700,color:#3d1a00
    classDef good fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    class m1,p1,a1 bad
    class k1 good
```

## Results

27 December 2026. All 16 cases, the refusals and the later change matched [EXPECTED.md](EXPECTED.md), in two full pipelines and one short one.

| Case | Runner `fixed` | Runner `reader` |
|---|---|---|
| 0 good role | works, 60 s | works, 58 s |
| 1 value is not a role ARN | mocked, 7 s | mocked, 8 s |
| 2 role does not exist | apply, 47 s | plan, 20 s |
| 3 role trusts the wrong service | apply, **666 s** | plan, 20 s |
| 4 runner may not pass the role | apply, 52 s | apply, 53 s |
| 5 role's policy lacks the table access | use, 64 s | plan, 23 s |
| 6 code creates its own role | apply, 63 s | apply, 65 s |
| 7 code looks the role up | plan, 23 s | works, 67 s |
| Later change by hand | use, 38 s | plan, 8 s |

- **Case 3 is slow** because the AWS provider repeats the call for 10 minutes (`functionPropagationTimeout` in its code). `timeouts { create = "1m" }` does not shorten it; this was tested in the second pipeline.
- **Another branch** cannot sign in, and does not see the protected variables.

## Use it in your own project

| Take | From |
|---|---|
| The tests | `module/tests/` |
| The two role checks that run during the plan | the `precondition` blocks in `module/main.tf` |
| The smallest runner policy | `runner-fixed` and `runner-reader` in `bootstrap.sh` |
| The pipeline | `.gitlab-ci.yml` |
