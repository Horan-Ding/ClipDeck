#!/bin/bash
set -euo pipefail
printf '%s\n' 'This v1 mirroring probe is retired for the CKSyncEngine source tree.' >&2
printf '%s\n' 'Use scripts/build-cloud-sync-engine-acceptance.sh for v2 acceptance.' >&2
exit 2
