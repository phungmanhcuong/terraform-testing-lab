# Written before the first run with faults (28 Dec 2026)

`yes` = I expect this check to catch the fault. `not possible` = this check does not work for the service; see README.md.

| Service | Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|---|
| ec2 | 1 metadata without token | every program on the server can read its AWS login (IMDSv1) | yes | yes | - | yes |
| ec2 | 2 disk is readable | the disk is not encrypted | - | yes | - | yes |
| ec2 | 3 disk has wrong name | `/dev/sdb` is an extra disk; the system disk keeps its old settings | - | - | - | yes |
| ec2 | 4 disk stays behind | the disk is kept when the server ends, and still costs money | - | yes | - | yes |
| ec2 | 5 ssh open to everyone | a new rule opens SSH to the world | yes | - | - | yes |
| ec2 | 6 app on other port | the app listens on 80, the firewall opens 8080 | - | yes | - | yes |
| ec2 | 7 start script not encoded | the start script is sent as plain text | - | yes | - | yes |
| ec2 | 8 silent server stays | only a stopped server is replaced, not one that does not answer | - | yes | - | - |
| ec2 | 9 no time to start | a server is judged after 0 seconds, so it never gets ready | - | yes | - | - |
| ec2 | 10 all in one zone | all servers are in the first zone | - | yes | - | yes |
| ec2 | 11 release never arrives | the group always uses version 1 of the template | - | yes | - | - |
| ec2 | 12 old servers stay | running servers are not replaced after a release | - | yes | - | - |
| ec2 | 13 extra servers are stopped | each apply sets the number back to the smallest one | - | - | - | yes |
| ec2 | 14 grows too late | new servers start at 95% load | - | yes | - | - |
| ec2 | 15 one server accepted | the rule for two servers is gone | - | yes | - | - |
| ec2 | 16 size for other processor | `t4g.micro` has an ARM processor, the image is for Intel | - | - | - | - |
| kms | 1 never renewed | no yearly renewal of the key | - | yes | - | yes |
| kms | 2 deleted after a week | only 7 days to notice that the key was deleted | - | yes | - | - |
| kms | 3 everyone may use it | the users are `*` | - | yes | - | - |
| kms | 4 admins read data | people who manage the key can also decrypt | - | yes | - | - |
| kms | 5 everyone locked out | the account is missing in the policy | - | yes | - | - |
| kms | 6 no data keys | without `GenerateDataKey`, S3 cannot store a file | - | yes | - | - |
| kms | 7 works for every app | the key does not ask for the name of the app | - | yes | - | - |
| kms | 8 rights can be passed on | grants are possible for everyone, not only for AWS services | - | yes | - | - |
| kms | 9 key is replaced | an option that needs a new key; the old one is deleted | - | - | - | yes |
| kms | 10 key is off | the key is switched off by the change | - | - | - | yes |
| kms | 11 files use the aws key | the bucket uses the key of AWS, not ours | - | yes | - | yes |
| kms | 12 every file asks kms | no bucket key: a paid request for each file | - | yes | - | - |
| kms | 13 name without alias | the name does not start with `alias/` | - | yes | yes | yes |
| kms | 14 name for another key | the name points to the key that AWS made for S3 | - | - | - | yes |
| cloudfront | 1 api answers are stored | one customer sees the orders of another one | - | yes | - | yes |
| cloudfront | 2 http is accepted | pages are sent without encryption | yes | yes | - | yes |
| cloudfront | 3 old encryption | TLS 1.0 is accepted | yes | yes | - | - |
| cloudfront | 4 everyone reads the bucket | any distribution of any customer may read the bucket | - | yes | - | yes |
| cloudfront | 5 api without encryption | CloudFront talks to the API over HTTP | - | yes | - | yes |
| cloudfront | 6 api path too short | the pattern is `/api`, so `/api/orders` goes to the bucket | - | - | - | yes |
| cloudfront | 7 orders cannot be placed | the API only gets GET requests | - | - | - | yes |
| cloudfront | 8 api gets wrong host | the API gets the host name of the website, and refuses | - | - | - | yes |
| cloudfront | 9 no start page | `/` shows an error | - | - | - | yes |
| cloudfront | 10 pages of the app missing | a bookmark such as `/orders/7` shows an error | - | - | - | yes |
| cloudfront | 11 bucket not signed | CloudFront does not sign its requests to the bucket | - | - | - | yes |
| cloudfront | 12 own address missing | the distribution does not know its address | - | - | - | yes |
| cloudfront | 13 certificate from any region | the rule for us-east-1 is gone | - | yes | - | - |
| cloudfront | 14 firewall forgotten | no web firewall in front | yes | yes | - | - |
| cloudfront | 15 headers forgotten | the API answers without security headers | - | yes | - | - |

# CloudTrail, added later, also written before its first run with faults (28 Dec 2026)

| Service | Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|---|
| cloudtrail | 1 trail is off | the trail exists, but logs nothing | - | yes | - | yes |
| cloudtrail | 2 one region only | nobody sees what happens in the other regions | yes | yes | - | yes |
| cloudtrail | 3 changed files not noticed | no check of the log files | yes | yes | - | yes |
| cloudtrail | 4 reading not logged | only changes are logged | - | yes | - | yes |
| cloudtrail | 5 slash is missing | the bucket without `/` at the end | - | yes | - | - |
| cloudtrail | 6 any trail may write | trails of other accounts can write into the bucket | - | yes | - | - |
| cloudtrail | 7 log without own key | the log files use the key of AWS | yes | yes | - | - |
| cloudtrail | 8 root alert misspelled | the filter looks for `root`, the events say `Root` | - | - | - | yes |
| cloudtrail | 9 and instead of or | the log must be stopped and deleted in the same event | - | - | - | yes |
| cloudtrail | 10 aws wakes you up | work of AWS itself also raises the root alert | - | - | - | yes |
| cloudtrail | 11 alarm looks elsewhere | the alarm reads another namespace than the filter writes | - | - | - | yes |
| cloudtrail | 12 nobody is told | the alarms have no receiver | yes | yes | - | yes |
| cloudtrail | 13 log kept for a month | the rule for one year is gone | - | yes | - | - |
| cloudtrail | 14 log group forever | the log group never deletes anything, and costs more each month | - | yes | - | - |
