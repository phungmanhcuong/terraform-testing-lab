# EC2, KMS, CloudTrail and CloudFront

[Back to the start](../README.md)

The three most used AWS services that this lab had not tested before, and CloudFront as an extra. All 60 faults are found without an AWS login.

```mermaid
flowchart LR
    f["60 faults"] --> a["Static<br/><b>11</b>"]
    f --> b["Mocked<br/><b>42</b>"]
    f --> c["Offline plan<br/><b>1</b>"]
    f --> d["Simulated AWS<br/><b>36</b>"]
    a & b & c & d --> e["Together<br/><b>60 of 60</b>"]
    classDef free fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    class a,b,c,d,e free
```

| Service | What the test does | Found |
|---|---|---|
| [EC2](#ec2) | starts servers, stops one, grows, applies again | 16 of 16 |
| [KMS](#kms) | encrypts data, changes the key, reads the data again | 15 of 15 |
| [CloudTrail](#cloudtrail) | lets five things happen, and looks which alert is raised | 14 of 14 |
| [CloudFront](#cloudfront) | sends seven requests through the settings | 15 of 15 |

**Why these?** They come from a [count of 2nd Watch customers](https://www.informationweek.com/cloud/infrastructure-as-a-service/aws-s3-data-transfer-among-its-most-popular-services-report-/d/d-id/1326180):

| Used by | Service | In this lab |
|---|---|---|
| 100% | S3 | tested before |
| 99% | **EC2** | **new** |
| 89% | SNS | tested before |
| 87% | **KMS** | **new** |
| 79% | SQS | tested before |
| 73% | **CloudTrail** | **new** |
| 67% | RDS, Route 53 | RDS: settings only; Route 53: not yet |
| 36% | CloudFront | new, as an extra |

The count is from 2016 and covers the customers of one company. No newer public count for each service was found.

## Run it

| Command | What it does | Time | Cost |
|---|---|---|---|
| `LANES=16 ./run-top-services.sh` | everything, 16 at a time | about 4 minutes | none, no login |
| `./run-aws-cli.sh top` | asks real AWS, creates nothing | about 1 minute | three paid requests, estimated under US$0.01 |

## What real AWS corrected

```mermaid
flowchart LR
    g["The good key policy"] --> l["4 checks without AWS<br/><b>all passed</b>"]
    g --> a["AWS Access Analyzer<br/><b>error</b>"]
    a --> w["DescribeKey with a condition<br/>that it does not know:<br/>never allowed"]
    w --> t["Fixed, and now<br/>a mocked test, and fault 14"]
    classDef free fill:#cfe8fc,stroke:#0b5cad,color:#0b2540
    classDef aws fill:#fde3cf,stroke:#b34700,color:#3d1a00
    class l,t free
    class a,w aws
```

The first "good" version had a real mistake, and no local check saw it. `aws accessanalyzer validate-policy` is free and creates nothing. Use it for every policy that you write.

On 30 December 2026 the test ran on real AWS, and **the module had a second mistake: nobody could store a file in its bucket.** S3 asks for the key with the name of the bucket, but the policy wanted the name of the app. The simulator did not look at key policies then. Now the module has a statement for S3, and the simulator refuses such a request with the same words as AWS. More: [Is the simulator like real AWS?](../fidelity/README.md)

## EC2

```mermaid
flowchart LR
    b["Load balancer"] -->|"8080 only"| g
    subgraph g ["Group: 2 to 6 servers, 2 zones"]
        s1["Server"]
        s2["Server"]
    end
    t["Template:<br/>image, disk, start script"] -->|"newest version"| g
    g -->|"does not answer"| r["Replaced"]
    g -->|"60% load"| m["One more"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS, asked only |
|---|---|---|---|---|---|---|
| 1 metadata without token | every program on the server can read its AWS login (IMDSv1) | **caught** | **caught** | - | **caught** | n/a |
| 2 disk is readable | the disk is not encrypted | - | **caught** | - | **caught** | n/a |
| 3 disk has wrong name | `/dev/sdb` is an extra disk; the system disk keeps its old settings | - | - | - | **caught** | n/a |
| 4 disk stays behind | the disk is kept when the server ends, and still costs money | - | **caught** | - | **caught** | n/a |
| 5 ssh open to everyone | a new rule opens SSH to the world | **caught** | - | - | **caught** | n/a |
| 6 app on other port | the app listens on 80, the firewall opens 8080 | - | **caught** | - | **caught** | n/a |
| 7 start script not encoded | the start script is sent as plain text | - | **caught** | - | **caught** | n/a |
| 8 silent server stays | only a stopped server is replaced, not one that does not answer | - | **caught** | - | - | n/a |
| 9 no time to start | a server is judged after 0 seconds, so it never gets ready | - | **caught** | - | - | n/a |
| 10 all in one zone | all servers are in the first zone | - | **caught** | - | **caught** | n/a |
| 11 release never arrives | the group always uses version 1 of the template | - | **caught** | - | - | n/a |
| 12 old servers stay | running servers are not replaced after a release | - | **caught** | - | - | n/a |
| 13 extra servers are stopped | each apply sets the number back to the smallest one | - | - | - | **caught** | n/a |
| 14 grows too late | new servers start at 95% load | - | **caught** | - | - | n/a |
| 15 one server accepted | the rule for two servers is gone | - | **caught** | - | - | n/a |
| 16 size for other processor | `t4g.micro` has an ARM processor, the image is for Intel | - | - | - | **caught** | **caught** |

- Fault 3 is easy to miss: the encrypted disk is there, but it is an **extra** one. The system disk has another name and stays unencrypted. The first good version had this mistake too; the simulator showed it.
- Fault 13: Terraform and the automatic scaling both set the number of servers. Without `ignore_changes`, each apply stops the extra servers.
- Fault 16 was found only by AWS at first (`aws ec2 run-instances --dry-run` starts nothing). Now the simulator compares the size with the image too.
- A new release is tested with mocks only. The simulator knows how to replace servers since 30 December 2026, but at once, not one after the other.

## KMS

```mermaid
sequenceDiagram
    participant T as Test
    participant K as Key
    participant B as Bucket
    T->>K: Encrypt "secret" for the app shop-data
    T->>B: Store a file
    T->>K: Apply the changed code
    T->>K: Decrypt for shop-data
    K-->>T: secret
    T->>K: Decrypt for another app
    K-->>T: refused
    T->>B: Read the file
    B-->>T: secret
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS, asked only |
|---|---|---|---|---|---|---|
| 1 never renewed | no yearly renewal of the key | - | **caught** | - | **caught** | n/a |
| 2 deleted after a week | only 7 days to notice that the key was deleted | - | **caught** | - | - | n/a |
| 3 everyone may use it | the users are `*` | - | **caught** | - | - | **caught** |
| 4 admins read data | people who manage the key can also decrypt | - | **caught** | - | - | - |
| 5 everyone locked out | the account is missing in the policy | **caught** | **caught** | - | - | - |
| 6 no data keys | without `GenerateDataKey`, S3 cannot store a file | - | **caught** | - | - | - |
| 7 works for every app | the key does not ask for the name of the app | - | **caught** | - | - | - |
| 8 rights can be passed on | grants are possible for everyone, not only for AWS services | - | **caught** | - | - | - |
| 9 key is replaced | an option that needs a new key; the old one is deleted | - | - | - | **caught** | n/a |
| 10 key is off | the key is switched off by the change | - | - | - | **caught** | n/a |
| 11 files use the aws key | the bucket uses the key of AWS, not ours | **caught** | **caught** | - | - | n/a |
| 12 every file asks kms | no bucket key: a paid request for each file | - | **caught** | - | - | n/a |
| 13 name without alias | the name does not start with `alias/` | - | **caught** | **caught** | **caught** | n/a |
| 14 right that never works | `DescribeKey` with a condition that it does not know | - | **caught** | - | - | **caught** |
| 15 name for another key | the name points to the key that AWS made for S3 | - | - | - | **caught** | n/a |

- **Fault 9 is the worst one:** one option makes a new key and deletes the old one. The mocked test passes, and the old data cannot be read any more.
- Fault 11: the simulated test passes, because the bucket exists already. When the line is deleted from the code, the provider keeps the old key and changes nothing. A new bucket would get the key of AWS.
- Access Analyzer finds fault 14 (a right that never works) and fault 3 (open to everyone). It does not find faults 4 to 8: these policies are valid, only wrong.
- The simulator checks key policies since 30 December 2026, for the login of the test. What other people may do is tested with mocks, as text.

## CloudTrail

```mermaid
flowchart LR
    w(["Something happens<br/>in any region"]) --> t["Trail"]
    t --> b[("Bucket<br/>encrypted, 400 days")]
    t --> l["Log group<br/>90 days"]
    l --> f{"Filter:<br/>root user?<br/>log stopped?<br/>access denied?"}
    f -->|yes| a["Alarm"] --> p(["Someone is told"])
    f -->|no| n["Only stored"]
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS, asked only |
|---|---|---|---|---|---|---|
| 1 trail is off | the trail exists, but logs nothing | - | **caught** | - | **caught** | n/a |
| 2 one region only | nobody sees what happens in the other regions | - | **caught** | - | **caught** | n/a |
| 3 changed files not noticed | no check of the log files | **caught** | **caught** | - | **caught** | n/a |
| 4 reading not logged | only changes are logged | - | **caught** | - | **caught** | n/a |
| 5 slash is missing | the bucket without `/` at the end | - | **caught** | - | **caught** | **caught** |
| 6 any trail may write | trails of other accounts can write into the bucket | - | **caught** | - | - | n/a |
| 7 log without own key | the log files use the key of AWS | **caught** | **caught** | - | - | n/a |
| 8 root alert misspelled | the filter looks for `root`, the events say `Root` | - | - | - | **caught** | **caught** |
| 9 and instead of or | the log must be stopped and deleted in the same event | - | - | - | **caught** | **caught** |
| 10 aws wakes you up | work of AWS itself also raises the root alert | - | - | - | **caught** | **caught** |
| 11 alarm looks elsewhere | the alarm reads another namespace than the filter writes | - | - | - | **caught** | n/a |
| 12 nobody is told | the alarms have no receiver | **caught** | **caught** | - | **caught** | n/a |
| 13 log kept for a month | the rule for one year is gone | - | **caught** | - | - | n/a |
| 14 log group forever | the log group never deletes anything, and costs more each month | - | **caught** | - | - | n/a |

- The simulator stores filters, but does not use them. The probe compares events and filters itself. **Real AWS gave the same answer** for the good filters and for faults 8, 9 and 10, with the same five events (`aws logs test-metric-filter`, creates nothing).
- Faults 8 to 11 are silent: trail, filter and alarm all exist, but nobody is ever told, or everyone all the time. Only an event that is sent through shows it.
- A filter compares text exactly: `root` is not `Root`.

## CloudFront

```mermaid
flowchart LR
    v(["Visitor"]) -->|"http"| h["Redirect to https"]
    v -->|"https"| c["CloudFront<br/>firewall, headers"]
    c -->|"/"| s[("Private bucket")]
    c -->|"/orders/7<br/>is not a file"| i["index.html"]
    c -->|"/api/*<br/>never stored"| a["API, https"]
    o["Another distribution"] -.-x|"no access"| s
```

| Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS | Real AWS, asked only |
|---|---|---|---|---|---|---|
| 1 api answers are stored | one customer sees the orders of another one | - | **caught** | - | **caught** | n/a |
| 2 http is accepted | pages are sent without encryption | **caught** | **caught** | - | **caught** | n/a |
| 3 old encryption | TLS 1.0 is accepted | **caught** | **caught** | - | - | n/a |
| 4 everyone reads the bucket | any distribution of any customer may read the bucket | - | **caught** | - | **caught** | n/a |
| 5 api without encryption | CloudFront talks to the API over HTTP | - | **caught** | - | **caught** | n/a |
| 6 api path too short | the pattern is `/api`, so `/api/orders` goes to the bucket | - | - | - | **caught** | n/a |
| 7 orders cannot be placed | the API only gets GET requests | - | - | - | **caught** | n/a |
| 8 api gets wrong host | the API gets the host name of the website, and refuses | - | - | - | **caught** | n/a |
| 9 no start page | `/` shows an error | - | - | - | **caught** | n/a |
| 10 pages of the app missing | a bookmark such as `/orders/7` shows an error | - | - | - | **caught** | n/a |
| 11 bucket not signed | CloudFront does not sign its requests to the bucket | - | - | - | **caught** | n/a |
| 12 own address missing | the distribution does not know its address | **caught** | - | - | **caught** | n/a |
| 13 certificate from any region | the rule for us-east-1 is gone | - | **caught** | - | - | n/a |
| 14 firewall forgotten | no web firewall in front | **caught** | **caught** | - | - | n/a |
| 15 headers forgotten | the API answers without security headers | - | **caught** | - | - | n/a |

- The simulator stores the settings, but it serves no requests. The probe reads the stored settings and answers as the CloudFront documentation describes. So it is a model of CloudFront, written for this lab.
- Fault 1 is a data leak without any error: the answer for one customer is stored and sent to the next one.
- The IDs of the four ready-made policies were compared with real AWS: all are right.

## About the results

28 December 2026, run again on 30 December 2026 with the corrected simulator. Terraform 1.17.3, AWS provider 6.75.0, moto 5.2.7. Logs: `results/top-services/` and `results/aws-cli/top-services.txt`. "n/a": not asked or not possible.

- [EXPECTED.md](EXPECTED.md) was written before the first run, except for KMS fault 14. 231 of 236 predictions were right. Wrong: KMS 5 (static), KMS 11 (static), KMS 11 (simulated), CloudFront 12 (static), CloudTrail 2 (static).
- After the first run, KMS fault 14 was added, so "name for another key" is now number 15. The EC2 test was corrected too: it took any image, and had caught fault 9 by accident.
- "Real AWS, asked only" is from 28 December 2026, when nothing was created there, except for CloudTrail 5. On 30 December 2026 the good versions and most faults ran on real AWS, with real servers, keys, trails and distributions: [results](../fidelity/README.md).
