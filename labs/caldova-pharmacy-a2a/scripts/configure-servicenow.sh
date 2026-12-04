#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  configure-servicenow.sh <subscription-id> [resource-group] [agent-name] [--dry-run]

Environment:
  SNOW_INSTANCE  ServiceNow instance URL, such as https://dev123456.service-now.com
  SNOW_USER      ServiceNow API username
  SNOW_PASSWORD  ServiceNow password. If omitted in an interactive terminal, the script prompts securely.

The default resource group is caldova-agents-rg.
The default agent is caldova-platform-sre.
EOF
}

DRY_RUN=false
POSITIONAL=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=true ;;
    -h|--help)
      usage
      exit 0
      ;;
    *) POSITIONAL+=("$arg") ;;
  esac
done
set -- "${POSITIONAL[@]}"

SUBSCRIPTION="${1:-}"
RESOURCE_GROUP="${2:-caldova-agents-rg}"
AGENT_NAME="${3:-caldova-platform-sre}"

[[ -n "$SUBSCRIPTION" ]] || { usage >&2; exit 2; }
command -v az >/dev/null || { echo "az is required" >&2; exit 1; }
command -v curl >/dev/null || { echo "curl is required" >&2; exit 1; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }

SNOW_INSTANCE="${SNOW_INSTANCE:-}"
SNOW_USER="${SNOW_USER:-}"
SNOW_PASSWORD="${SNOW_PASSWORD:-}"

[[ -n "$SNOW_INSTANCE" ]] || { echo "SNOW_INSTANCE is required" >&2; exit 2; }
[[ -n "$SNOW_USER" ]] || { echo "SNOW_USER is required" >&2; exit 2; }
if [[ -z "$SNOW_PASSWORD" ]]; then
  [[ -t 0 ]] || { echo "SNOW_PASSWORD is required in non-interactive mode" >&2; exit 2; }
  read -r -s -p "ServiceNow password: " SNOW_PASSWORD
  printf '\n'
fi

SNOW_INSTANCE="${SNOW_INSTANCE%/}"
if [[ ! "$SNOW_INSTANCE" =~ ^https://[A-Za-z0-9.-]+\.service-now\.com$ ]]; then
  echo "SNOW_INSTANCE must be an HTTPS service-now.com instance URL" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
APPLY_EXTRAS="${REPO_ROOT}/sreagent-templates/bicep/apply-extras.sh"
[[ -x "$APPLY_EXTRAS" ]] || { echo "Missing executable: $APPLY_EXTRAS" >&2; exit 1; }

AUTH_FILE=$(mktemp)
EXTRAS_FILE=$(mktemp)
DP_AUTH_FILE=$(mktemp)
DP_RESPONSE_FILE=$(mktemp)
cleanup() {
  rm -f "$AUTH_FILE" "$EXTRAS_FILE" "$DP_AUTH_FILE" "$DP_RESPONSE_FILE"
}
trap cleanup EXIT
chmod 600 "$AUTH_FILE" "$EXTRAS_FILE" "$DP_AUTH_FILE" "$DP_RESPONSE_FILE"

escape_curl_config() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '%s' "$value"
}

printf 'user = "%s:%s"\n' \
  "$(escape_curl_config "$SNOW_USER")" \
  "$(escape_curl_config "$SNOW_PASSWORD")" > "$AUTH_FILE"

CONNECTION_KEY=$(jq -cn \
  --arg endpoint "$SNOW_INSTANCE" \
  --arg username "$SNOW_USER" \
  --arg password "$SNOW_PASSWORD" \
  '{endpoint:$endpoint,username:$username,password:$password}')

jq -n \
  --arg instance "$SNOW_INSTANCE" \
  --arg connectionKey "$CONNECTION_KEY" \
  '{
    incidentPlatforms: [
      {
        name: "servicenow",
        spec: {
          platformType: "ServiceNow",
          connectionUrl: $instance,
          connectionKey: $connectionKey
        }
      }
    ],
    incidentFilters: [
      {
        metadata: {
          name: "caldova-servicenow-p1p2"
        },
        spec: {
          incidentPlatform: "ServiceNow",
          isEnabled: true,
          priorities: ["1", "2"],
          handlingAgent: "servicenow-incident-responder",
          agentMode: "Review",
          maxAutomatedInvestigationAttempts: 3,
          mergeEnabled: true,
          mergeWindowHours: 1
        }
      }
    ]
  }' > "$EXTRAS_FILE"

if [[ "$DRY_RUN" == "true" ]]; then
  jq '{
    incidentPlatform: .incidentPlatforms[0].spec.platformType,
    connectionUrl: .incidentPlatforms[0].spec.connectionUrl,
    responsePlan: .incidentFilters[0]
  }' "$EXTRAS_FILE"
  exit 0
fi

curl --silent --show-error --fail \
  --config "$AUTH_FILE" \
  --get "${SNOW_INSTANCE}/api/now/table/sys_user" \
  --data-urlencode "sysparm_limit=1" \
  --data-urlencode "sysparm_fields=sys_id" \
  --header "Accept: application/json" \
  --output /dev/null
echo "ServiceNow API credentials verified."

az account set --subscription "$SUBSCRIPTION"
bash "$APPLY_EXTRAS" \
  "$SUBSCRIPTION" \
  "$RESOURCE_GROUP" \
  "$AGENT_NAME" \
  "$EXTRAS_FILE"

ARM_URL="https://management.azure.com/subscriptions/${SUBSCRIPTION}/resourceGroups/${RESOURCE_GROUP}/providers/Microsoft.App/agents/${AGENT_NAME}?api-version=2025-05-01-preview"
AGENT_JSON=$(az rest --method GET --url "$ARM_URL" --output json)
echo "$AGENT_JSON" | jq -e \
  --arg instance "$SNOW_INSTANCE" \
  '.properties.incidentManagementConfiguration.type == "ServiceNow"
    and .properties.incidentManagementConfiguration.connectionUrl == $instance' >/dev/null

AGENT_ENDPOINT=$(echo "$AGENT_JSON" | jq -r '.properties.agentEndpoint // empty')
[[ -n "$AGENT_ENDPOINT" ]] || { echo "Agent endpoint was not returned by ARM" >&2; exit 1; }
DP_TOKEN=$(az account get-access-token --resource https://azuresre.dev --query accessToken --output tsv)
printf 'header = "Authorization: Bearer %s"\n' "$DP_TOKEN" > "$DP_AUTH_FILE"
DP_STATUS=$(curl --silent --show-error \
  --config "$DP_AUTH_FILE" \
  --output "$DP_RESPONSE_FILE" \
  --write-out '%{http_code}' \
  "${AGENT_ENDPOINT}/api/v2/extendedAgent/incidentFilters/caldova-servicenow-p1p2")
[[ "$DP_STATUS" == "200" ]] || {
  echo "Response-plan verification failed with HTTP ${DP_STATUS}" >&2
  exit 1
}
jq -e '
  .properties.incidentPlatform == "ServiceNow"
  and .properties.isEnabled == true
  and .properties.priorities == ["1", "2"]
  and .properties.handlingAgent == "servicenow-incident-responder"
  and .properties.agentMode == "Review"
' "$DP_RESPONSE_FILE" >/dev/null

echo "ServiceNow is configured on ${AGENT_NAME}."
echo "Response plan caldova-servicenow-p1p2 routes priorities 1 and 2 to servicenow-incident-responder in Review mode."
