#!/bin/bash
# Records flows on real AWS, all at once, and then deletes what is left. Usage: record.sh <run, 8 characters> <flow>[:fault] ...
cd "$(dirname "$0")/.." || exit 2; PY=work/sim/bin/python; run=$1; shift
trap '$PY fidelity/clean.py delete "$run"' EXIT
printf '%s\n' "$@" | xargs -P "${LANES:-16}" -I{} bash -c 'IFS=: read -r f x <<<"{}"; '"$PY"' fidelity/run.py real "$f" $x --run '"$run"
