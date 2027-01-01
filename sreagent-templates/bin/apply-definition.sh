#!/usr/bin/env bash
# apply-definition.sh — Dry-run and apply an agent definition folder to an existing SRE Agent (preview).
#
# Usage:
#   ./apply-definition.sh -s <sub> -g <rg> -n <agent-name> <definition-folder> [options]
#
# Options:
#   -e, --environment <name>   Use parameters/<name>.json from the folder
#   -p, --param <name=value>   Parameter value (repeatable)
#   --secret <name>            secureString parameter, read from environment variable <name>
#                              or a hidden prompt (repeatable). Never printed.
#   --dry-run-only             Validate only; change nothing
#
# Runs a dry run and stops if it is invalid, then applies and waits for the result. An apply
# creates or updates the resources in the folder and never deletes. The agent must already exist.
#
# Requires az (logged in), curl 7.84+, jq and tar.
# Docs: https://sre.azure.com/docs/reference/agent-definitions#apply-with-the-api
# Will be replaced by `az sre definition` commands when they're available.

set -euo pipefail

usage() { sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

SUB="" RG="" AGENT="" DIR="" ENVIRONMENT="" DRY_RUN_ONLY=false PARAMS='{}'
while [[ $# -gt 0 ]]; do
  case "$1" in
    -s|--subscription)   SUB="$2"; shift 2 ;;
    -g|--resource-group) RG="$2"; shift 2 ;;
    -n|--agent-name)     AGENT="$2"; shift 2 ;;
    -e|--environment)    ENVIRONMENT="$2"; shift 2 ;;
    -p|--param)          [[ "$2" == *=* ]] || { echo "Error: --param expects name=value" >&2; exit 1; }
                         PARAMS=$(VALUE="${2#*=}" jq -c --arg k "${2%%=*}" '.[$k] = env.VALUE' <<< "$PARAMS"); shift 2 ;;
    --secret)            [[ "$2" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Error: invalid parameter name '$2'" >&2; exit 1; }
                         secret="${!2:-}"
                         [[ -n "$secret" ]] || { read -rsp "Value for $2: " secret; echo >&2; }
                         PARAMS=$(VALUE="$secret" jq -c --arg k "$2" '.[$k] = env.VALUE' <<< "$PARAMS"); shift 2 ;;
    --dry-run-only)      DRY_RUN_ONLY=true; shift ;;
    -h|--help)           usage 0 ;;
    -*)                  echo "Unknown option: $1" >&2; usage 1 ;;
    *)                   DIR="$1"; shift ;;
  esac
done

[[ -n "$SUB" && -n "$RG" && -n "$AGENT" && -n "$DIR" ]] || usage 1
[[ -f "$DIR/sreagent.md" ]] || { echo "Error: $DIR/sreagent.md not found" >&2; exit 1; }
for tool in az curl jq tar; do
  command -v "$tool" >/dev/null || { echo "Error: $tool is required" >&2; exit 1; }
done

ENDPOINT=$(az rest -m GET -o tsv --query properties.agentEndpoint \
  --url "https://management.azure.com/subscriptions/${SUB}/resourceGroups/${RG}/providers/Microsoft.App/agents/${AGENT}?api-version=2026-07-01")
[[ -n "$ENDPOINT" ]] || { echo "Error: could not read the endpoint of agent ${AGENT}" >&2; exit 1; }
ENDPOINT="${ENDPOINT%/}"
PROPERTIES=$(jq -c --arg e "$ENVIRONMENT" '{mode: "Incremental", parameters: .} + (if $e == "" then {} else {environment: $e} end)' <<< "$PARAMS")

# The token and properties go through file descriptors, so they never appear in process arguments.
auth_header() { printf 'Authorization: Bearer %s\n' "$(az account get-access-token --resource https://azuresre.dev --query accessToken -o tsv)"; }

# PUTs the folder as a .tar.gz. Prints the body, then a line: <status> <operation path> <retry-after>.
put_definition() {
  tar -czf - -C "$DIR" . | curl -sS -X PUT "${ENDPOINT}/api/v2/extendedAgent/definitions/default$1" \
    -H @<(auth_header) \
    -F "properties=<"<(printf '%s' "$PROPERTIES")";type=application/json" \
    -F "package=@-;filename=definition.tar.gz;type=application/gzip" \
    -w '\n%{http_code} %header{azure-asyncoperation} %header{retry-after}'
}

print_items() {
  jq -r '(.error // empty | "Error: \(.code): \(.message)"),
    (.error.details[]? | "  \(.file) \(.field // "") \(.code): \(.message)"),
    (.items[]? | "  \(.result)\t\(.kind)\t\(.name)\(if .code then "\t\(.code): \(.message)" else "" end)"),
    (if (.ignoredFiles // []) != [] then "  Ignored: \(.ignoredFiles | join(", "))" else empty end)' <<< "$1" 2>/dev/null \
    || printf '%s\n' "$1"
}

echo "Dry run: ${DIR} -> ${AGENT}"
response=$(put_definition "?dryRun=true")
read -r code _ <<< "${response##*$'\n'}"
body="${response%$'\n'*}"
print_items "$body"
if [[ "$code" != 200 ]] || ! jq -e '.valid == true' <<< "$body" >/dev/null 2>&1; then
  echo "Dry run failed (HTTP ${code}). Nothing was changed." >&2
  exit 1
fi
[[ "$DRY_RUN_ONLY" == true ]] && { echo "Dry run passed. Nothing was changed."; exit 0; }

echo "Applying..."
response=$(put_definition "")
read -r code operation retry <<< "${response##*$'\n'}"
body="${response%$'\n'*}"
[[ "$code" == 202 ]] || { print_items "$body"; echo "Apply was not accepted (HTTP ${code})." >&2; exit 1; }
operation="${operation:-/api/v2/extendedAgent/definitions/default/operations/$(jq -r '.id' <<< "$body")}"

while :; do
  sleep "${retry:-5}"
  body=$(curl -sS -f "${ENDPOINT}${operation}" -H @<(auth_header))
  status=$(jq -r '.status' <<< "$body")
  [[ "$status" == InProgress ]] || break
  echo "  ${status}..."
done

jq -r '"\(.status): " + (.counts // {} | to_entries | map("\(.key) \(.value)") | join(", "))' <<< "$body"
print_items "$(jq -c '.items = [.items[]? | select(.result == "Failed" or .result == "Skipped")] | .ignoredFiles = []' <<< "$body")"
[[ "$status" == Succeeded ]] || exit 1
