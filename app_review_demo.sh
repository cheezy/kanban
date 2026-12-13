#!/bin/bash
# Creates or resets the demo account Apple's App Review team signs in with to try
# the Stride iPhone app (W2824), on production.
#
#   ./app_review_demo.sh create someone@example.com
#   ./app_review_demo.sh reset someone@example.com
#
# create: makes the account and its demo board, then prints the email and a random
#         password ONCE. Paste both into App Store Connect (App Review Information);
#         the password cannot be looked up again. It refuses an email that already
#         has an account and changes nothing.
# reset:  deletes the demo board of that account and builds it again, so tasks Apple
#         approved are waiting in Review again. The password is left as it is.
#
# This script takes no password and passes none: the server makes one. It runs
# Kanban.Release.create_app_review_demo/1 or reset_app_review_demo/1 in the running
# app on Fly (kanban-prod, /app/bin/kanban). Set DRY_RUN=1 to print the command
# instead of running it.

set -euo pipefail

usage() {
  echo "Usage: $0 create|reset someone@example.com" >&2
  exit 2
}

[ "$#" -eq 2 ] || usage

action="$1"
email="$2"

case "$action" in
  create) function="create_app_review_demo" ;;
  reset) function="reset_app_review_demo" ;;
  *) usage ;;
esac

# Letters, digits and . _ % + - before one @, then a dotted domain. Nothing else is
# accepted, so nothing in the address can break out of the quoting below.
email_pattern='^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$'

if [ "${#email}" -gt 160 ] || ! [[ "$email" =~ $email_pattern ]]; then
  echo "Refusing: '$email' is not a plain email address." >&2
  exit 2
fi

remote="/app/bin/kanban rpc 'Kanban.Release.${function}(\"${email}\")'"

if [ "${DRY_RUN:-}" = "1" ]; then
  printf '%q ' fly ssh console -a kanban-prod -C "$remote"
  echo
  exit 0
fi

exec fly ssh console -a kanban-prod -C "$remote"
