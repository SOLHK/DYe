#!/usr/bin/env bash

set -euo pipefail

# The two Theos targets share .theos and must run sequentially.
make selfsign-arm64 FINALPACKAGE=1
make selfsign-arm64e FINALPACKAGE=1
