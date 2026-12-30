# Expected results

Written on 30 December 2026, before the first run on real AWS. The question: the good version of each flow passes on the simulator (moto 5.2.7). Does it also pass on real AWS?

| Flow | Expected on real AWS | Why |
|---|---|---|
| fan-out | pass | the same was tried by hand on 28 December |
| upgrade | pass | same |
| network, without NAT gateways | pass | nothing depends on another account |
| access | **fails** | the role trusts a role that does not exist |
| two-regions, buckets only | pass | a missing role is not checked, I think |
| order-events | **fails** | the archive counts its events much later |
| file-intake | pass | |
| order-saga | **fails** | the role of the workflow does not exist |
| ordered-payments | pass | |
| tenants | pass | |
| release | pass | |
| web-platform | **fails** | the network has no internet gateway, the certificate is not confirmed |
| ec2 | **fails** | the image is chosen for the simulator |
| kms | **fails** | the roles in the key policy do not exist |
| cloudtrail | **fails** | key, role and topic do not exist |
| cloudfront | **fails** | the certificate does not exist |

So 8 of 16 good flows would fail, although the simulator accepts them all.

Expected share of equal values, simulator against real AWS, before any correction: 85%.

## What came out

The first run on real AWS, with the tests as they were:

- **14 of 16 flows as expected.** Wrong: fan-out failed (its probe read each queue only once), and ec2 failed for another reason (the image was fine, but a replaced server was still in the list).
- So 9 of 16 good flows failed on real AWS, although the simulator accepted them all.
- Moto alone gave the same value in 68% of the cases, not in 85%.
- Network ran without its first try: my change for it did not fit, so it was repeated the same day, and passed.
