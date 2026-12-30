#!/bin/bash
# Is the simulator like real AWS? Sends the recorded requests to it again and compares every value. No AWS login, about 1 minute.
# Usage: run-fidelity.sh [options of pytest]. Needs uv. See fidelity/README.md.
. "$(dirname "$0")/lib.sh"; simulator || exit 2
cd "$L/fidelity" && exec "$W/sim/bin/python" -m pytest -q -p no:cacheprovider "$@"
