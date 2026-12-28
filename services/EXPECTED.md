# Written before the first run with faults (28 Dec 2026)

`yes` = I expect this check to catch the fault. The last column is a guess about real AWS and is not tested here.

| Service | Fault | What was changed | Static | Mocked | Offline plan | Real AWS (guess) |
|---|---|---|---|---|---|---|
| lambda | 1 handler name wrong | handler `app.main` does not exist in the code | - | - | - | yes |
| lambda | 2 default memory too small | default memory is 64 MB; Lambda needs 128 | - | yes | yes | yes |
| lambda | 3 runtime retired | runtime `python3.7`, which AWS no longer accepts | - | - | - | yes |
| lambda | 4 log group name wrong | log group `/lambda/<name>`, which Lambda does not write to | - | yes | - | - |
| lambda | 5 logs kept forever | no retention | - | yes | - | - |
| lambda | 6 code change not seen | no `source_code_hash` | - | yes | - | - |
| lambda | 7 table setting misspelled | the setting is called `TABEL` | - | yes | - | yes |
| api-gateway | 1 any api may call function | permission without `source_arn` | yes | yes | - | - |
| api-gateway | 2 permission for wrong service | permission for EventBridge instead of API Gateway | - | yes | - | yes |
| api-gateway | 3 route without slash | route `GET items/{id}` | - | yes | - | yes |
| api-gateway | 4 payload version unknown | payload version 3.0, which does not exist | - | - | - | yes |
| api-gateway | 5 changes do not go live | `auto_deploy` is off | - | yes | - | yes |
| api-gateway | 6 integration type wrong | type `LAMBDA_PROXY`, which does not exist | yes | yes | yes | yes |
| api-gateway | 7 no request limit | no throttling | - | yes | - | - |
| api-gateway | 8 route is open | anyone may call the route | - | yes | - | - |
| opensearch | 1 disk not encrypted | no encryption on disk | yes | yes | - | - |
| opensearch | 2 http allowed | HTTP without encryption is accepted | yes | yes | - | - |
| opensearch | 3 everyone has access | policy for everyone | yes | yes | - | - |
| opensearch | 4 both nodes in one zone | zone awareness is always off | - | yes | - | - |
| opensearch | 5 name limit too long | the rule allows 40 characters; AWS allows 28 | - | yes | - | yes |
| opensearch | 6 instance type incomplete | instance type without `.search` | - | - | - | yes |
| opensearch | 7 old tls allowed | TLS 1.0 is accepted | yes | yes | - | - |
| dynamodb-events | 1 no start position | no `starting_position` | - | - | - | yes |
| dynamodb-events | 2 retries without end | no limit of retries | - | yes | - | - |
| dynamodb-events | 3 failed events are lost | no queue for failed changes | - | yes | - | - |
| dynamodb-events | 4 stream has keys only | the stream carries the keys only | - | yes | - | - |
| dynamodb-events | 5 expiry column wrong | expiry reads the column `expires` | - | yes | - | - |
| dynamodb-events | 6 filter misspelled | the filter says `eventname` | - | yes | - | yes |
| sqs | 1 message visible too early | visibility timeout is always 30 s | yes | yes | - | - |
| sqs | 2 failed messages are lost | no link to the queue for failed messages | - | yes | - | - |
| sqs | 3 fifo name without ending | a FIFO queue without `.fifo` in its name | - | - | yes | yes |
| sqs | 4 queue not encrypted | the main queue is not encrypted | yes | yes | - | - |
| sqs | 5 failed messages expire early | failed messages are kept for 1 day | - | yes | - | - |
| s3 | 1 public policy allowed | one of the four public access blocks is off | yes | yes | - | - |
| s3 | 2 versions not kept | versioning is off | - | yes | - | - |
| s3 | 3 current files are deleted | the rule deletes current files after 90 days | - | yes | - | - |
| s3 | 4 name rule too loose | capital letters are accepted | - | yes | - | yes |
| s3 | 5 cheaper storage too early | move to STANDARD_IA after 10 days; AWS asks for 30 | - | - | - | yes |
