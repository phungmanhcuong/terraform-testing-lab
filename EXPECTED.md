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
