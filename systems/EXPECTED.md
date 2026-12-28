# Written before the first run with faults (28 Dec 2026)

`yes` = I expect this check to catch the fault. `not possible` = this check does not work for the system; see README.md.

| System | Fault | What was changed | Static | Mocked | Offline plan | Simulated AWS |
|---|---|---|---|---|---|---|
| order-events | 1 test events count | events from `shop.test` are treated as real orders | - | yes | - | yes |
| order-events | 2 limit is off by one | an order of exactly 1000 is reviewed too | - | - | - | yes |
| order-events | 3 order number is empty | the new shape reads `$.id`, not `$.detail.id` | - | - | - | yes |
| order-events | 4 cancelled orders are sent | the warehouse also gets cancelled orders | - | yes | - | yes |
| order-events | 5 undelivered orders are lost | no queue for orders that cannot be delivered | - | yes | - | - |
| order-events | 6 any rule may send | queue policy without a condition | - | yes | - | - |
| order-events | 7 rule on wrong bus | the rules listen to the default bus | - | yes | - | yes |
| order-events | 8 archive is incomplete | the archive keeps paid orders only | - | yes | - | yes |
| file-intake | 1 every folder counts | CSV files in all folders start the worker, also its own results | - | yes | - | yes |
| file-intake | 2 ending in capitals | the filter looks for `.CSV` | - | - | - | yes |
| file-intake | 3 results in the same folder | results go to `in/results/`: an endless loop | - | yes | yes | yes |
| file-intake | 4 deleting is work | deleting a file also starts the worker | - | yes | - | yes |
| file-intake | 5 second rule replaces first | a second notification resource; a bucket can have only one | - | - | - | yes |
| file-intake | 6 worker cannot write | the policy names the folder, not the files in it | - | - | yes | - |
| file-intake | 7 column has other name | the table column is `key`, the worker writes `file` | - | yes | - | yes |
| file-intake | 8 file is done twice | a message comes back while the worker is still busy | - | yes | - | - |
| file-intake | 9 broken file never leaves | no limit of tries | - | yes | - | - |
| order-saga | 1 stock does not come back | a failed payment does not return the stock | - | yes | not possible | yes |
| order-saga | 2 stock below zero | stock is taken without a condition | - | yes | not possible | yes |
| order-saga | 3 too little comes back | always one piece comes back | - | yes | not possible | yes |
| order-saga | 4 order runs twice | the same order can be started again | - | yes | not possible | yes |
| order-saga | 5 error name misspelled | the workflow waits for an error that does not exist | - | - | not possible | yes |
| order-saga | 6 refused looks good | a refused order ends as a success | - | yes | not possible | yes |
| order-saga | 7 quantity is the price | the customer pays the quantity, not the price | - | - | not possible | yes |
| order-saga | 8 no time limit | the workflow can wait for a year | - | yes | not possible | - |
| tenants | 1 customers are numbered | names use the position in the list, so a new customer moves the others | - | yes | yes | yes |
| tenants | 2 names are cut | only the first 4 letters of a customer are used | - | yes | - | - |
| tenants | 3 all tables open | a customer can read the tables of all | - | - | yes | - |
| tenants | 4 special wish ignored | everyone keeps files for 30 days | - | yes | - | - |
| tenants | 5 files go with the bucket | removing a customer deletes all files at once | - | yes | - | - |
| tenants | 6 name rule too loose | capital letters and `_` are accepted | - | yes | - | - |
| tenants | 7 one bucket for all | all customers share a bucket | - | yes | - | yes |
| tenants | 8 files path missing | the policy names the bucket, not the files in it | - | - | yes | - |
| ordered-payments | 1 duplicates get through | the topic does not recognise a repeated payment | - | yes | - | yes |
| ordered-payments | 2 failed queue without order | the queue for failed payments is a normal one | - | yes | - | - |
| ordered-payments | 3 payment is wrapped | payments arrive inside an SNS envelope | - | - | - | yes |
| ordered-payments | 4 one customer blocks all | order is kept for the whole queue, not for each customer | - | yes | - | - |
| ordered-payments | 5 only one try | one short error puts a payment aside | - | yes | - | yes |
| ordered-payments | 6 failed payments expire first | failed payments are kept for 1 day | - | yes | - | - |
| ordered-payments | 7 failed payments are mixed | all readers use the same failed queue | - | - | - | yes |
| ordered-payments | 8 one reader forgotten | the mail system gets nothing | - | - | - | yes |
| release | 1 try out for everyone | the stable version is always the newest one | yes | yes | - | yes |
| release | 2 percent is not a share | 10 percent is sent as 10, not as 0.1 | - | yes | - | yes |
| release | 3 no version is made | the function is changed without a new version | - | - | - | yes |
| release | 4 caller may not use alias | the permission is for the function, not for the alias | - | yes | - | - |
| release | 5 alarm watches function only | the alarm does not look at the alias | - | yes | - | - |
| release | 6 alarm comes late | 100 errors before the alarm | - | yes | - | - |
| release | 7 try out too large | 90 percent is accepted as a try-out | - | yes | - | - |
| release | 8 share for old version | the 10 percent go to the stable version again | - | yes | - | yes |
| web-platform | 1 container on other port | the container opens port 80 | - | yes | - | yes |
| web-platform | 2 firewall on other port | the containers accept port 80 only | - | yes | - | yes |
| web-platform | 3 health page wrong | the health check asks for `/healthz` | - | yes | - | - |
| web-platform | 4 http stays open | HTTP is answered without encryption | yes | yes | - | yes |
| web-platform | 5 containers in public subnets | containers run in the public subnets | - | yes | - | yes |
| web-platform | 6 containers open to everyone | everyone can reach the containers directly | yes | yes | - | yes |
| web-platform | 7 gap during release | old containers stop before the new ones work | - | yes | - | - |
| web-platform | 8 last requests are cut | a container ends before its last requests | - | yes | - | - |
| web-platform | 9 app looks for other table | the app gets a table name that does not exist | - | - | - | yes |
| web-platform | 10 one container accepted | the rule for two containers is gone | - | yes | - | - |
