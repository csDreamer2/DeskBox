#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/package.sh
open "$PWD/dist/DeskBox.app"
