# Written before the first run with faults (28 Dec 2026)

`yes` = I expect this check to catch the fault. `not possible` = this check does not work for the scenario; see README.md.

| Scenario | Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|---|
| fan-out | 1 type misspelled | the filter looks at `kind`, the messages have `type` | - | yes | - | yes |
| fan-out | 2 any topic may send | queue policy without a condition | - | yes | - | - |
| fan-out | 3 all go to one queue | every subscription goes to the first queue | - | yes | - | yes |
| fan-out | 4 message is wrapped | the message arrives inside an SNS envelope | - | yes | - | yes |
| fan-out | 5 failed messages are mixed | all queues share one queue for failed messages | - | yes | - | - |
| upgrade | 1 table renamed only | new name in the code, but no `moved` block | - | yes | - | yes |
| upgrade | 2 buckets swapped | the `moved` blocks mix up two buckets | - | yes | - | yes |
| upgrade | 3 key renamed | the key column has a new name; AWS can only make a new table | - | - | - | yes |
| upgrade | 4 bucket names changed | new bucket names; AWS can only make new buckets | - | - | - | yes |
| upgrade | 5 recovery lost | recovery is turned off by the upgrade | - | yes | - | - |
| network | 1 ranges overlap | the first private range is also the last public one | - | yes | - | yes |
| network | 2 private uses internet gateway | private subnets go directly to the internet | - | yes | - | - |
| network | 3 nat in private subnet | the NAT gateway has no way out | - | yes | - | - |
| network | 4 one nat for all | zones b and c depend on zone a | - | yes | - | - |
| network | 5 database open to network | everything in the network reaches the database | - | yes | - | - |
| network | 6 private in one zone | all private subnets are in zone a | - | yes | - | - |
| network | 7 ssh open to everyone | a new rule opens SSH to the world | yes | - | - | - |
| network | 8 range rule too loose | very small networks are accepted | - | yes | - | - |
| access | 1 external id not checked | the role can be used without the agreed text | yes | - | yes | - |
| access | 2 whole account trusted | every role of the other account is trusted | - | - | yes | - |
| access | 3 condition turned around | only a wrong text is accepted | - | - | yes | - |
| access | 4 any role can be passed | `iam:PassRole` for every role | - | - | yes | - |
| access | 5 files path missing | the policy names the bucket, not the files in it | - | - | yes | - |
| access | 6 everything except iam | `NotAction` allows everything else | - | - | yes | - |
| access | 7 limit forgotten | no permissions boundary | yes | yes | - | - |
| workflow | 1 next step misspelled | after Pay comes a step that does not exist | - | yes | not possible | not possible |
| workflow | 2 error not handled | a failed payment ends the workflow; the reservation stays | - | yes | not possible | not possible |
| workflow | 3 failed order looks good | after Undo the workflow ends as a success | - | yes | not possible | not possible |
| workflow | 4 no time limit | the payment step can wait for a year | - | yes | not possible | not possible |
| workflow | 5 payment done twice | the payment is repeated after every error | - | yes | not possible | not possible |
| workflow | 6 express workflow | steps can run more than once | - | yes | not possible | not possible |
| environments | 1 change is ignored | the defaults win over the change | - | yes | - | not possible |
| environments | 2 empty values win | values that were not given replace the defaults | - | yes | - | not possible |
| environments | 3 production has no standby | no second database in production | - | yes | - | not possible |
| environments | 4 no backups accepted | the rule for backups is gone | - | yes | - | not possible |
| environments | 5 password in state | the password is in the code and in the state | - | yes | - | not possible |
| environments | 6 production can be deleted | no deletion protection | yes | yes | - | not possible |
| environments | 7 unknown environment accepted | the rule for the environment name is gone | - | yes | - | not possible |
| two-regions | 1 copy in the same region | both buckets are in the main region | - | yes | - | yes |
| two-regions | 2 region forgotten once | the versioning setting is sent to the default region | - | - | - | - |
| two-regions | 3 main has no versions | copying needs versions on both sides | - | yes | - | yes |
| two-regions | 4 deleted files stay | deleted files stay in the copy | - | yes | - | - |
| two-regions | 5 copying is off | the rule exists, but is off | - | yes | - | - |
| two-regions | 6 table copy without recovery | the copy of the table cannot be restored | - | yes | - | - |
| two-regions | 7 same region accepted | the rule for two regions is gone | - | yes | - | - |

# Written before the first check with the AWS CLI on real AWS (28 Dec 2026)

| Check | I expect |
|---|---|
| Workflow, `validate-state-machine-definition` | refuses fault 1 only; faults 2 to 6 are valid for AWS |
| Access, Access Analyzer | no error for the good policies and for any fault; perhaps a warning for fault 6 |
| Access, policy simulator | fault 4 may pass an admin role, fault 5 cannot read a file, fault 6 may delete a table; the good policy may do none of these |
| Sizes | AWS offers both database sizes with PostgreSQL 17; OpenSearch knows `t3.small.search`, not `t3.small` |
| Fan-out, real messages | faults 1, 3 and 4 are seen; faults 2 and 5 are not |
| Upgrade, real data | faults 1 to 4 lose data or fail; fault 5 is not seen; version 2 keeps the data |
| Network | AWS refuses overlapping subnets |
| S3 | AWS refuses STANDARD_IA after 10 days for old versions |
