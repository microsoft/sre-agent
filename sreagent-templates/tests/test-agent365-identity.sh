#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "${TMP_DIR}/bin"
cat > "${TMP_DIR}/bin/az" <<'AZ'
#!/usr/bin/env bash
exit 1
AZ
chmod +x "${TMP_DIR}/bin/az"
export PATH="${TMP_DIR}/bin:${PATH}"

COMMON_ARGS=(
  --recipe caldova-platform-azmon-lawappinsights-a2a
  --subscription test-subscription
  --non-interactive
  --no-telemetry
  --set lawId=/subscriptions/test-subscription/resourceGroups/platform/providers/Microsoft.OperationalInsights/workspaces/platform-law
  --set appInsightsId=/subscriptions/test-subscription/resourceGroups/platform/providers/Microsoft.Insights/components/platform-ai
  --set appInsightsAppId=platform-ai-app-id
)

"${ROOT}/bin/new-agent.sh" "${COMMON_ARGS[@]}" \
  --set enableAgent365Identity=false \
  --output "${TMP_DIR}/bash-disabled" >/dev/null

jq -e '
  .agent365.enabled == false
  and .agent365.sponsorObjectId == ""
  and .agent365.agentUser.domain == ""
' "${TMP_DIR}/bash-disabled/agent.json" >/dev/null

"${ROOT}/bin/new-agent.sh" "${COMMON_ARGS[@]}" \
  --set enableAgent365Identity=true \
  --set agentIdentitySponsorObjectId=11111111-2222-3333-4444-555555555555 \
  --set agentUserDomain=example.onmicrosoft.com \
  --output "${TMP_DIR}/bash-enabled" >/dev/null

jq -e '
  .agent365 == {
    "enabled": true,
    "identityName": "caldova-platform-sre-agent-identity",
    "sponsorObjectId": "11111111-2222-3333-4444-555555555555",
    "tenantId": "",
    "agentUser": {
      "userName": "caldova-platform-sre-a365",
      "domain": "example.onmicrosoft.com",
      "displayName": "Caldova Platform SRE Agent"
    }
  }
' "${TMP_DIR}/bash-enabled/agent.json" >/dev/null

"${ROOT}/bicep/assemble-agent.sh" "${TMP_DIR}/bash-disabled" \
  --output "${TMP_DIR}/bash-disabled-assembled" >/dev/null
jq -e '.parameters.enableAgent365Identity.value == false' \
  "${TMP_DIR}/bash-disabled-assembled.parameters.json" >/dev/null
jq -e '
  (.incidentPlatforms | length) == 0
  and (.incidentFilters | length) == 0
  and (.subagents | length) == 0
  and (.hooks | length) == 1
  and (.scheduledTasks | length) == 0
  and .toolPermissions.ask == ["RunAzCliWriteCommands"]
' "${TMP_DIR}/bash-disabled-assembled.extras.json" >/dev/null
jq -e '
  .subagents == 0
  and ."incident-filters" == 0
  and ."incident-platforms" == 0
' "${TMP_DIR}/bash-disabled/expected-config.json" >/dev/null

"${ROOT}/bin/new-agent.sh" "${COMMON_ARGS[@]}" \
  --set enableAgent365Identity=false \
  --set enableServiceNow=true \
  --set snowInstance=https://example.service-now.com \
  --set snowUser=test-user \
  --set snowPassword=test-password \
  --set snowAssignmentGroup=platform-group-sys-id \
  --output "${TMP_DIR}/bash-servicenow" >/dev/null

"${ROOT}/bicep/assemble-agent.sh" "${TMP_DIR}/bash-servicenow" \
  --output "${TMP_DIR}/bash-servicenow-assembled" >/dev/null
jq -e '
  (.incidentPlatforms | length) == 1
  and .incidentPlatforms[0].spec.platformType == "ServiceNow"
  and (.incidentFilters | length) == 1
  and .incidentFilters[0].spec.handlingAgent == "servicenow-incident-responder"
  and .incidentFilters[0].spec.assignmentGroups == ["platform-group-sys-id"]
  and (.scheduledTasks | length) == 0
  and (.subagents | length) == 1
  and (.hooks | length) == 1
  and .toolPermissions.ask == ["RunAzCliWriteCommands"]
  and (.subagents[0].spec.tools | contains(["AcknowledgeServiceNowIncident","PostServiceNowDiscussionEntry","UpdateServiceNowIncident","ResolveServiceNowIncident","GetServiceNowIncident","GetServiceNowIncidentJournal","RemoteAgent"]))
' "${TMP_DIR}/bash-servicenow-assembled.extras.json" >/dev/null
jq -e '
  .subagents == 1
  and ."incident-filters" == 1
  and ."incident-platforms" == 1
' "${TMP_DIR}/bash-servicenow/expected-config.json" >/dev/null
grep -F 'scope: "/subscriptions/test-subscription/resourceGroups/caldova-pharmacy-showcase-orders-rg"' "${TMP_DIR}/bash-servicenow/roles.yaml" >/dev/null

if "${ROOT}/bin/new-agent.sh" "${COMMON_ARGS[@]}" \
  --set enableAgent365Identity=false \
  --set enableServiceNow=true \
  --output "${TMP_DIR}/bash-servicenow-missing" >"${TMP_DIR}/snow-missing.out" 2>"${TMP_DIR}/snow-missing.err"; then
  echo "Expected enabled ServiceNow generation with missing credentials to fail" >&2
  exit 1
fi
grep -Eq '(snowInstance|snowUser|snowPassword|snowAssignmentGroup) is required' "${TMP_DIR}/snow-missing.err"

"${ROOT}/bicep/assemble-agent.sh" "${TMP_DIR}/bash-enabled" \
  --output "${TMP_DIR}/bash-enabled-assembled" >/dev/null
jq -e '
  .parameters.enableAgent365Identity.value == true
  and .parameters.agentIdentityName.value == "caldova-platform-sre-agent-identity"
  and .parameters.agentIdentitySponsorObjectId.value == "11111111-2222-3333-4444-555555555555"
  and .parameters.agentIdentityTenantId.value == ""
  and .parameters.agentUserName.value == "caldova-platform-sre-a365"
  and .parameters.agentUserDomain.value == "example.onmicrosoft.com"
  and .parameters.agentUserDisplayName.value == "Caldova Platform SRE Agent"
' "${TMP_DIR}/bash-enabled-assembled.parameters.json" >/dev/null

cp -R "${TMP_DIR}/bash-enabled" "${TMP_DIR}/missing-required"
jq '
  .agent365.sponsorObjectId = ""
  | .agent365.agentUser.domain = ""
' "${TMP_DIR}/missing-required/agent.json" > "${TMP_DIR}/missing-required/agent.json.tmp"
mv "${TMP_DIR}/missing-required/agent.json.tmp" "${TMP_DIR}/missing-required/agent.json"

if "${ROOT}/bicep/assemble-agent.sh" "${TMP_DIR}/missing-required" \
  --output "${TMP_DIR}/missing-required-assembled" >"${TMP_DIR}/missing.out" 2>"${TMP_DIR}/missing.err"; then
  echo "Expected Agent 365 assembly with missing required values to fail" >&2
  exit 1
fi
grep -q 'agent365.sponsorObjectId' "${TMP_DIR}/missing.err"
grep -q 'agent365.agentUser.domain' "${TMP_DIR}/missing.err"

pwsh -NoProfile -File "${ROOT}/bin/ps/New-Agent.ps1" \
  -Recipe caldova-platform-azmon-lawappinsights-a2a \
  -Subscription test-subscription \
  -NonInteractive \
  -NoTelemetry \
  -Set 'lawId=/subscriptions/test-subscription/resourceGroups/platform/providers/Microsoft.OperationalInsights/workspaces/platform-law,appInsightsId=/subscriptions/test-subscription/resourceGroups/platform/providers/Microsoft.Insights/components/platform-ai,appInsightsAppId=platform-ai-app-id,enableAgent365Identity=false,enableServiceNow=false' \
  -Output "${TMP_DIR}/ps-disabled" >/dev/null

jq -e '.agent365.enabled == false' "${TMP_DIR}/ps-disabled/agent.json" >/dev/null

pwsh -NoProfile -File "${ROOT}/bin/ps/New-Agent.ps1" \
  -Recipe caldova-platform-azmon-lawappinsights-a2a \
  -Subscription test-subscription \
  -NonInteractive \
  -NoTelemetry \
  -Set 'lawId=/subscriptions/test-subscription/resourceGroups/platform/providers/Microsoft.OperationalInsights/workspaces/platform-law,appInsightsId=/subscriptions/test-subscription/resourceGroups/platform/providers/Microsoft.Insights/components/platform-ai,appInsightsAppId=platform-ai-app-id,enableAgent365Identity=false,enableServiceNow=true,snowInstance=https://example.service-now.com,snowUser=test-user,snowPassword=test-password,snowAssignmentGroup=platform-group-sys-id' \
  -Output "${TMP_DIR}/ps-servicenow" >/dev/null

pwsh -NoProfile -File "${ROOT}/bicep/Assemble-Agent.ps1" \
  -ConfigDir "${TMP_DIR}/ps-disabled" \
  -Output "${TMP_DIR}/ps-disabled-assembled" >/dev/null
jq -e '
  (.incidentPlatforms | length) == 0
  and (.incidentFilters | length) == 0
  and (.subagents | length) == 0
' "${TMP_DIR}/ps-disabled-assembled.extras.json" >/dev/null

pwsh -NoProfile -File "${ROOT}/bicep/Assemble-Agent.ps1" \
  -ConfigDir "${TMP_DIR}/ps-servicenow" \
  -Output "${TMP_DIR}/ps-servicenow-assembled" >/dev/null
jq -e '
  (.incidentPlatforms | length) == 1
  and (.incidentFilters | length) == 1
  and .incidentFilters[0].spec.assignmentGroups == ["platform-group-sys-id"]
  and (.subagents | length) == 1
' "${TMP_DIR}/ps-servicenow-assembled.extras.json" >/dev/null
grep -F 'scope: "/subscriptions/test-subscription/resourceGroups/caldova-pharmacy-showcase-risk-rg"' "${TMP_DIR}/ps-servicenow/roles.yaml" >/dev/null

for team in orders:caldova-orders-azmon-lawappinsights-a2a medication-risk:caldova-medication-risk-azmon-lawappinsights-a2a; do
  slug="${team%%:*}"
  team_recipe="${team#*:}"
  for state in false true; do
    team_args=(
      --recipe "$team_recipe"
      --subscription test-subscription
      --non-interactive
      --no-telemetry
      --set lawId=/subscriptions/test-subscription/resourceGroups/team/providers/Microsoft.OperationalInsights/workspaces/team-law
      --set appInsightsId=/subscriptions/test-subscription/resourceGroups/team/providers/Microsoft.Insights/components/team-ai
      --set appInsightsAppId=team-ai-app-id
      --set enableServiceNow="$state"
      --output "${TMP_DIR}/${slug}-${state}"
    )
    if [[ "$state" == "true" ]]; then
      team_args+=(--set snowInstance=https://example.service-now.com --set snowUser=test-user --set snowPassword=test-password --set snowAssignmentGroup="${slug}-group-sys-id")
    fi
    "${ROOT}/bin/new-agent.sh" "${team_args[@]}" >/dev/null
    "${ROOT}/bicep/assemble-agent.sh" "${TMP_DIR}/${slug}-${state}" --output "${TMP_DIR}/${slug}-${state}-assembled" >/dev/null
    if [[ "$state" == "true" ]]; then
      jq -e --arg slug "$slug" '
        (.incidentPlatforms | length) == 1
        and (.incidentFilters | length) == 1
        and .incidentFilters[0].spec.handlingAgent == ("servicenow-" + $slug + "-responder")
        and .incidentFilters[0].spec.assignmentGroups == [$slug + "-group-sys-id"]
        and (.subagents | length) == 1
        and (.subagents[0].spec.tools | contains(["AcknowledgeServiceNowIncident","GetServiceNowIncident","GetServiceNowIncidentJournal","ResolveServiceNowIncident"]))
      ' "${TMP_DIR}/${slug}-${state}-assembled.extras.json" >/dev/null
      jq -e '.subagents == 1 and ."incident-filters" == 1 and ."incident-platforms" == 1' "${TMP_DIR}/${slug}-${state}/expected-config.json" >/dev/null
    else
      jq -e '(.incidentPlatforms | length) == 0 and (.incidentFilters | length) == 0 and (.subagents | length) == 0 and (.hooks | length) == 1' "${TMP_DIR}/${slug}-${state}-assembled.extras.json" >/dev/null
      jq -e '.subagents == 0 and ."incident-filters" == 0 and ."incident-platforms" == 0' "${TMP_DIR}/${slug}-${state}/expected-config.json" >/dev/null
    fi
  done
done

pwsh -NoProfile -File "${ROOT}/bicep/Assemble-Agent.ps1" \
  -ConfigDir "${TMP_DIR}/bash-enabled" \
  -Output "${TMP_DIR}/ps-enabled-assembled" >/dev/null
jq -e '
  .parameters.enableAgent365Identity.value == true
  and .parameters.agentIdentitySponsorObjectId.value == "11111111-2222-3333-4444-555555555555"
  and .parameters.agentUserDomain.value == "example.onmicrosoft.com"
' "${TMP_DIR}/ps-enabled-assembled.parameters.json" >/dev/null

echo "Agent 365 identity tests passed."
