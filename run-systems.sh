#!/bin/bash
# Seven complete systems: something goes in at the start, and the test looks at what comes out at the end. No AWS login.
# Usage: run-systems.sh [good | <system>]. Same steps and tools as run-scenarios.sh.
SET=systems exec "$(dirname "$0")/run-scenarios.sh" "$@"
