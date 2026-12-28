# Terraform testing lab

Which Terraform test finds which mistake? This lab puts 7 mistakes into a small module, runs 4 kinds of check on each, and records what was caught.

```mermaid
flowchart LR
    code["Terraform module<br/>good, or with 1 of 7 faults"] --> s["Static checks<br/>caught 0 of 7"]
    s --> m["Mocked tests<br/>caught 6 of 7"]
    m --> o["Offline plan<br/>caught 1 of 7"]
    o --> a["Real AWS<br/>caught 4 of 7"]
    subgraph free ["No AWS login, no cost"]
        s
        m
        o
    end
    subgraph paid ["AWS login"]
        a
    end
    classDef none fill:#e8eaed,stroke:#5f6368,color:#202124
    classDef good fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    class s none
    class m,o,a good
```

**Main result:** mocked tests and the offline plan together caught all 7 faults, without AWS. Real AWS is still needed to show that the resources can be created and work.

| Read | To learn |
|---|---|
| [How the tests work](docs/how-the-tests-work.md) | the module, each kind of test, each fault |
| [GitLab CI lab](gitlab-ci/README.md) | a pipeline with a limited runner and IAM roles made by hand |
| [Expected results](EXPECTED.md) | what was predicted before the first AWS run |
| `page/index.html` | the full guide; clone the repository and open it in a browser |

## Which test do I need?

```mermaid
flowchart TD
    q{"What do you want to know?"}
    q -->|"Are my defaults, options<br/>and input rules right?"| m["Mocked test<br/><code>module/tests/table.tftest.hcl</code>"]
    q -->|"Does the AWS provider<br/>accept my settings?"| o["Offline plan with fake keys<br/><code>module/tests/provider.tftest.hcl</code>"]
    q -->|"Can AWS create it,<br/>and does it work?"| a["Real AWS test<br/><code>aws/real.tftest.hcl</code>"]
    q -->|"Is the pipeline's role<br/>allowed to do it?"| g["Pipeline test<br/><code>gitlab-ci/</code>"]
```

## Start

Works on Linux and macOS. Needs `bash`, `curl`, `unzip`, `patch` and `openssl`; the AWS tests also need the AWS CLI.

```mermaid
flowchart LR
    t["1. Get the tools<br/><code>./get-tools.sh</code>"] --> off["2. Run offline<br/><code>./run-offline.sh</code>"]
    off --> stop(["Enough for most changes"])
    off --> login["3. Sign in to a<br/>test account"]
    login --> allow["4. Allow that account<br/><code>.expected-account</code>"]
    allow --> aws["5. Run on AWS<br/><code>./run-aws.sh good</code>"]
```

1. `./get-tools.sh` downloads Terraform, TFLint and Trivy into `bin/` and checks them. Nothing is installed.
2. `./run-offline.sh` needs no login.
3. For the AWS tests only, sign in to a **test** account and allow it once:

   ```bash
   aws sts get-caller-identity --query Account --output text | tr -d '\n' | openssl dgst -sha256 -r | cut -c1-8 > .expected-account
   ```

| Command | What it does | Time | Cost |
|---|---|---|---|
| `./run-offline.sh` | good module and 7 faults: static checks, mocked tests, offline plan | about 1 minute | none, no login |
| `./run-aws.sh good` | creates 2 tables, writes and reads one item, deletes them | about 1.5 minutes | under US$0.01 |
| `./run-aws.sh all` | the 7 faults, deletion protection and the policy check | about 5 minutes | under US$0.01 |
| `./check-clean.sh` | lists test tables still in AWS (should be 0) | seconds | none |

## What protects your AWS account

`run-aws.sh` stops before it creates anything if the account is wrong or old test tables exist. It cleans up after a failure too.

```mermaid
flowchart TD
    start(["./run-aws.sh"]) --> acc{"Is this the<br/>allowed account?"}
    acc -->|no| s1["Stop"]
    acc -->|yes| old{"Test tables from<br/>an earlier run?"}
    old -->|yes| s2["Stop"]
    old -->|no| pre["Choose a new prefix<br/><code>tftest-1a2b3c4d-</code>"]
    pre --> run["Create, test and delete<br/>tables in us-east-1"]
    run -->|"passed, failed<br/>or interrupted"| clean["Delete tables left over<br/>with this prefix only"]
    clean --> count["Count test tables still in AWS"]
    classDef stop fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class s1,s2 stop
```

AWS keeps a system backup for 35 days when a table with point-in-time recovery is deleted. These backups were empty and are free.

## Results

27 December 2026, Terraform 1.17.3, AWS provider 6.75.0.

| Fault | Static checks | Mocked tests | Offline plan | Real AWS |
|---|---|---|---|---|
| 1 Protection off by default | - | **caught** | - | - |
| 2 Plain table gets an index | - | **caught** | - (1) | **caught** |
| 3 Recovery never on | - | **caught** | - | - |
| 4 Name rule too loose | - | **caught** | - | - |
| 5 Policy ARN too wide | - | **caught** | - | **caught** |
| 6 Output is fixed | - | **caught** | - | **caught** |
| 7 Index column not declared | - | - | **caught** | **caught** |
| **Caught** | **0** | **6** | **1** | **4** |

(1) Caught when the plan is made for both values of the option: `faults/plan-both-options.tftest.hcl`.

- All 12 expectations in [EXPECTED.md](EXPECTED.md), written before the AWS runs, were right.
- The first AWS run (`results/aws-good-first-try`) failed because of a mistake in the test file, not in the module.
- Account numbers are removed from the logs. `111122223333` is AWS's example number.

## Folders

```mermaid
flowchart LR
    root["terraform-testing-lab"]
    root --> module["<code>module/</code><br/>the example and its offline tests"]
    root --> faults["<code>faults/</code><br/>the 7 faults, as patches"]
    root --> aws["<code>aws/</code><br/>the tests on real AWS"]
    root --> ci["<code>gitlab-ci/</code><br/>the pipeline lab"]
    root --> results["<code>results/</code><br/>all logs and tables"]
    root --> page["<code>page/</code><br/>the guide"]
```

`bin/` (tools) and `work/` (temporary copies) are made when you run the scripts and are not in Git.
