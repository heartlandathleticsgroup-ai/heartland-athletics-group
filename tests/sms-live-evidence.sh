#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/public-exact-readback.sh"
verify_public_assets \
  'subscribe/sms/' 'subscribe/sms/index.html' \
  'subscribe/' 'subscribe/index.html' \
  'privacy/' 'privacy/index.html' \
  'sms-terms/' 'sms-terms/index.html' \
  'subscribe/email/' 'subscribe/email/index.html' \
  'assets/assets/hag-logo.png' 'assets/assets/hag-logo.png'
echo 'PASS: publicly reachable exact evidence, privacy, terms and unchanged email form; no signup or messaging requests made.'
