# Modules for networks, APIs and sign-in

29 modules, from Network Firewall to Cognito. On 30 December 2026, 25 of them were created, changed and deleted on real AWS. A recorder kept
every request and answer. The recordings are in
[mockkit-terraform](https://github.com/phungmanhcuong/mockkit-terraform/tree/main/tests/recordings), which answers like AWS from them.

The other four pass on that mock, but not in this form on real AWS:

| Module | On real AWS |
|---|---|
| `dns` | Everything was created. Then the check in the test stopped, because it looked for a fixed name. Corrected, not run again |
| `dns-ways` | Refused: two records with the same address. Corrected, not run again |
| `transit-more` | Created. A later change was refused. Corrected, not run again |
| `firewall-shared` | Never run, because of the cost |

## Commands

| | |
|---|---|
| Record some modules again | `python fidelity/record_network.py <8 letters or digits, a-f> firewall vpn` |
| Is something left on AWS? | `python fidelity/clean_network.py list <the same 8>` |
| Delete what is left | `python fidelity/clean_network.py delete <the same 8>`, then `clean.py delete` |

**This costs money.** A firewall endpoint is about 0.40 US dollars for each hour or part of an hour. Every name begins with `tftest-` and the 8
signs of the run, and the cleaner deletes only those.
