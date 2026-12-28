# Written before the first run on AWS

The order of checks is: mocked, offline plan, plan on AWS, apply, use. A case stops at the first one that fails.
`fixed` = the runner may only pass the hand-made roles. `reader` = it may also read and simulate them, so the module checks the role during plan.

| Case | Stopped by, fixed | Stopped by, reader |
|---|---|---|
| 0 good role | nothing | nothing |
| 1 value is not a role ARN | mocked | mocked |
| 2 role does not exist | apply | plan |
| 3 role trusts the wrong service | apply | plan |
| 4 runner may not pass the role | apply | apply |
| 5 role's policy lacks the table access | use | plan |
| 6 code creates its own role | apply | apply |
| 7 code looks the role up | plan | nothing |
| Later change: the table access is removed from the good role | use | plan |

The same list, with the expected messages, is in `cases/cases.txt`; the pipeline is green only when each case matches.
All refusals in `scripts/limits.sh` must come from AWS, and another branch must not be able to sign in.
