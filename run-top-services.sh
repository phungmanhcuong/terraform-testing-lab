#!/bin/bash
# EC2, KMS, CloudTrail and CloudFront: each service is created and used on a simulated AWS. No AWS login.
# Usage: run-top-services.sh [good | <service>]. Same steps and tools as run-scenarios.sh.
SET=top-services exec "$(dirname "$0")/run-scenarios.sh" "$@"
