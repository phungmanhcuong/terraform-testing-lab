# Written before any AWS run (27 Dec 2026)

| Test | I expect |
|---|---|
| Good module on AWS | passes, tables removed |
| 1 protection off by default | NOT caught: AWS accepts it, and the real test sets the value itself |
| 2 plain table gets an index | caught: the plain table's index column is not declared |
| 3 recovery never on | NOT caught: AWS accepts it |
| 4 name rule too loose | NOT caught: AWS allows capital letters |
| 5 policy ARN too wide | caught: "*" is not a DynamoDB ARN |
| 6 output is fixed | caught: the query goes to a table that does not exist |
| 7 index column not declared | caught at plan, before AWS is asked; AWS itself refuses it too |
| Policy simulator | right ARN: this table's index only. Faulty ARN "*": other tables too |
| Protected table | created; clean-up fails; the table stays |
| Mocked and offline runs | no AWS request in the debug log |
| Data source with fake keys | fails, because it calls AWS |

# Written before the first run of cases 8 to 23 (28 Dec 2026)

`yes` = I expect this check to catch the fault. "Mocked, first set" is `table.tftest.hcl`; "second set" is `more.tftest.hcl`, written for these cases.

| Fault | Static | Mocked, first set | Mocked, second set | Offline plan | Real AWS |
|---|---|---|---|---|---|
| 8 billing value wrong | yes | yes | yes | yes | yes |
| 9 option not used | yes | - | - | - | - |
| 10 reference has a typo | yes | yes | yes | yes | yes |
| 11 capacity missing | - | - | - | yes | yes |
| 12 main key not declared | - | - | - | yes | yes |
| 13 index name changed | - | yes | - | - | yes |
| 14 index uses another column | - | - | - | - | yes |
| 15 index column is a number | - | - | - | - | yes |
| 16 protection option ignored | - | - | yes | - | yes, at clean-up |
| 17 stream never on | - | - | yes | - | - |
| 18 stream without old values | - | - | yes | - | - |
| 19 index copies everything | - | - | yes | - | - |
| 20 name limit too long | - | - | yes | - | - |
| 21 policy ARN without index | - | yes | - | - | - |
| 22 later change ignored | - | - | yes | - | - |
| 23 plain table gets a stream | - | - | yes | - | yes |

I also expect the second set to miss faults 1 to 7, except fault 4 (name rule).
