# Terraform testing lab

Which Terraform test finds which mistake? This lab puts 23 mistakes into a small module, runs 5 checks on each, and records what was caught.

```mermaid
flowchart LR
    code["Terraform module<br/>with 1 of<br/>23 faults"] --> s["Static<br/>checks<br/><b>4</b>"]
    s -->|"+9"| m["Mocked tests,<br/>first set<br/><b>13</b>"]
    m -->|"+2"| o["Offline<br/>plan<br/><b>15</b>"]
    o -->|"+5"| m2["Mocked tests,<br/>second set<br/><b>20</b>"]
    m2 -->|"+3"| a["Real<br/>AWS<br/><b>23</b>"]
    classDef free fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef paid fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class s,m,o,m2 free
    class a paid
```

The numbers are the faults caught so far. Blue needs no AWS login and costs nothing. Orange needs AWS.

- **20 of 23 faults were caught without AWS.** Before the second set of mocked tests it was 15: write a test for every option, in both directions.
- **3 faults were found only on real AWS**, all by creating or using the table: capacity missing, index on another column, index column with the wrong type.
- **9 faults did not show on AWS at all and were caught only by mocked tests** that state the wanted value, such as a stream that is never on.

| Read | To learn |
|---|---|
| [How the tests work](docs/how-the-tests-work.md) | the module, each kind of test, each fault |
| [Tests for six AWS services](services/README.md) | Lambda, API Gateway, OpenSearch, DynamoDB events, SQS and S3, with 38 more faults |
| [Seven complex scenarios](scenarios/README.md) | upgrades without data loss, fan-out, network, access, workflow, environments and two regions, with 45 faults, a simulated AWS and a double check on real AWS |
| [Seven complete systems](systems/README.md) | something goes in at the start, the test looks at what comes out at the end: event bus, file intake, order saga, ordered payments, tenants, release and web platform, with 59 faults on a simulated AWS |
| [EC2, KMS, CloudTrail and CloudFront](top-services/README.md) | servers that are replaced, a key that changes, events that raise an alert, requests to a website, with 60 faults on a simulated AWS, and questions to real AWS |
| [Networks, APIs and sign-in](network-services/README.md) | 29 modules, from Network Firewall to Cognito; 25 of them ran completely on real AWS |
| [Is the simulator like real AWS?](fidelity/README.md) | 159 recordings of real AWS, compared value by value: more than 99% the same, and 152 of 152 test verdicts |
| [GitLab CI lab](gitlab-ci/README.md) | a pipeline with a limited runner and IAM roles made by hand |
| [Expected results](EXPECTED.md) | what was predicted before the first AWS run |
| `page/index.html` | the full guide for faults 1 to 7; clone the repository and open it in a browser |

## Which test do I need?

```mermaid
flowchart TD
    q{"What do you want to know?"}
    q -->|"Are my defaults, options<br/>and input rules right?"| m["Mocked tests<br/><code>module/tests/table.tftest.hcl</code><br/><code>module/tests/more.tftest.hcl</code>"]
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
| `./run-offline.sh` | good module and 23 faults: static checks, mocked tests, offline plan | about 1 minute | none, no login |
| `./run-services.sh` | six service modules and their 38 faults, offline | about 1 minute | none, no login |
| `./run-scenarios.sh` | seven complex scenarios and their 45 faults, with a simulated AWS | about 5 minutes | none, no login |
| `./run-systems.sh` | seven complete systems and their 59 faults; `LANES=16` runs 16 at a time | about 9 minutes with `LANES=16` | none, no login |
| `./run-top-services.sh` | EC2, KMS, CloudTrail and CloudFront; `LANES=16` runs 16 at a time | about 4 minutes with `LANES=16` | none, no login |
| `./run-fidelity.sh` | compares the simulator with recorded answers of real AWS | about 1 minute | none, no login |
| `./run-locks.sh` | which lock keeps the data when a table gets a new key or name, with a simulated AWS | about 1 minute | none, no login |
| `./run-aws.sh good` | creates 2 tables, writes and reads one item, deletes them | about 1.5 minutes | under US$0.01 |
| `./run-aws.sh all` | faults 1 to 7, deletion protection and the policy check | about 5 minutes | under US$0.01 |
| `./run-aws.sh more` | faults 8 to 23 | about 5.5 minutes | under US$0.01 |
| `./run-aws-cli.sh read` | asks AWS to check workflows, policies and sizes | about 1.5 minutes | none |
| `./run-aws-cli.sh top` | asks AWS about servers, key policies, alert filters and CloudFront; creates nothing | about 1 minute | estimated under US$0.01 |
| `./run-aws-cli.sh live` | sends real messages and does real upgrades, then deletes everything | about 9 minutes | estimated under US$0.01 |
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

AWS keeps a system backup for 35 days when a table with point-in-time recovery is deleted. These backups are free.

## Results

27 and 28 December 2026, Terraform 1.17.3, AWS provider 6.75.0. Each fault is one patch in `faults/`.

| Fault | Static | Mocked, first set | Mocked, second set | Offline plan | Real AWS |
|---|---|---|---|---|---|
| 1 Protection off by default | - | **caught** | - | - | - |
| 2 Plain table gets an index | - | **caught** | - | - (1) | **caught** |
| 3 Recovery never on | - | **caught** | **caught** | - | - |
| 4 Name rule too loose | - | **caught** | **caught** | - | - |
| 5 Policy ARN too wide | - | **caught** | - | - | **caught** |
| 6 Output is fixed | - | **caught** | - | - | **caught** |
| 7 Index column not declared | - | - | - | **caught** | **caught** |
| 8 Billing value wrong | **caught** | **caught** | **caught** | **caught** | **caught** |
| 9 Option not used | **caught** | - | - | - | - |
| 10 Reference has a typo | **caught** | **caught** | **caught** | **caught** | **caught** |
| 11 Capacity missing | - | - | - | - | **caught** |
| 12 Main key not declared | - | - | - | **caught** | **caught** |
| 13 Index name changed | - | **caught** | - | - | **caught** |
| 14 Index uses another column | - | - | - | - | **caught** |
| 15 Index column is a number | - | - | - | - | **caught** |
| 16 Protection option ignored | **caught** | - | **caught** | - | **caught** |
| 17 Stream never on | - | - | **caught** | - | - |
| 18 Stream without old values | - | - | **caught** | - | - |
| 19 Index copies everything | - | - | **caught** | - | - |
| 20 Name limit too long | - | - | **caught** | - | - |
| 21 Policy ARN without index | - | **caught** | - | - | - |
| 22 Later change ignored | - | - | **caught** | - | - |
| 23 Plain table gets a stream | - | **caught** | **caught** | - | **caught** |
| **Caught** | **4** | **11** | **11** | **4** | **13** |

(1) Caught when the plan is made for both values of the option: `faults/plan-both-options.tftest.hcl`.

- **Predictions:** [EXPECTED.md](EXPECTED.md) was written before the runs. Faults 1 to 7: all 12 right. Faults 8 to 23: 77 of 80 right, and all 16 for AWS. Wrong were: 11 (offline plan accepts it), 16 (TFLint sees the unused option) and 23 (the mocked provider knows this rule). The second set also caught fault 3, which was not expected.
- Fault 21 was rewritten after its first offline run: TFLint had complained about its style, not about the mistake.
- The first AWS run (`results/aws-good-first-try`) failed because of a mistake in the test file, not in the module.
- Account numbers are removed from the logs. `111122223333` is AWS's example number.

## Folders

```mermaid
flowchart LR
    root["terraform-testing-lab"]
    root --> module["<code>module/</code><br/>the example and its offline tests"]
    root --> faults["<code>faults/</code><br/>the 23 faults, as patches"]
    root --> aws["<code>aws/</code><br/>the tests on real AWS"]
    root --> svc["<code>services/</code><br/>six services, 38 faults"]
    root --> sce["<code>scenarios/</code><br/>seven scenarios, 45 faults"]
    root --> sys["<code>systems/</code><br/>seven systems, 59 faults"]
    root --> top["<code>top-services/</code><br/>four services, 60 faults"]
    root --> net["<code>network-services/</code><br/>29 modules for networks, APIs and sign-in"]
    root --> fid["<code>fidelity/</code><br/>recordings of real AWS and the comparison"]
    root --> sim["<code>simulator/</code><br/>moto, corrected to be like real AWS"]
    root --> ci["<code>gitlab-ci/</code><br/>the pipeline lab"]
    root --> results["<code>results/</code><br/>all logs and tables"]
    root --> page["<code>page/</code><br/>the guide"]
```

`bin/` (tools) and `work/` (temporary copies) are made when you run the scripts and are not in Git.
