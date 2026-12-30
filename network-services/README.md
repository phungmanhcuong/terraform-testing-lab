# Modules for networks, APIs and sign-in

These modules were created, changed and deleted on real AWS on 30 December 2026. A recorder kept every request and answer. The recordings
are in [mockkit-terraform](https://github.com/phungmanhcuong/mockkit-terraform/tree/main/tests/recordings), which answers like AWS from them.

| | |
|---|---|
| Record some modules again | `python fidelity/record_network.py <8 letters or digits, a-f> firewall vpn` |
| Is something left on AWS? | `python fidelity/clean_network.py list <the same 8>` |
| Delete what is left | `python fidelity/clean_network.py delete <the same 8>`, then `clean.py delete` |

**This costs money.** A firewall endpoint is about 0.40 US dollars for each hour or part of an hour. Every name begins with `tftest-` and the 8
signs of the run, and the cleaner deletes only those.
