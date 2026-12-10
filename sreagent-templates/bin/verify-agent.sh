#!/usr/bin/env bash
# verify-agent.sh — Verify an SRE Agent deployment is complete.
#
# Usage:
#   ./verify-agent.sh <subscription> <resource-group> <agent-name> [--expected <config-dir>]
#
# Queries ARM + data-plane APIs and prints a pass/fail table.
# If --expected is given, compares counts against the config directory.
# PreToolUse hook matchers must match at least one enabled tool.

set -uo pipefail

# ── Colors ──
if [[ -t 1 ]]; then
  GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' CYAN='\033[0;36m' BOLD='\033[1m' NC='\033[0m'
else
  GREEN='' RED='' YELLOW='' CYAN='' BOLD='' NC=''
fi

SUB="${1:?subscription-id required}"
RG="${2:?resource-group required}"
AGENT="${3:?agent-name required}"
EXPECTED_DIR=""
EXPECTED_CONFIG=""
shift 3
while [[ $# -gt 0 ]]; do
  case "$1" in
    --expected) EXPECTED_DIR="$2"; shift 2 ;;
    *) shift ;;
  esac
done

# Load expected-config.json if present
if [[ -n "$EXPECTED_DIR" && -f "${EXPECTED_DIR}/expected-config.json" ]]; then
  EXPECTED_CONFIG=$(cat "${EXPECTED_DIR}/expected-config.json")
fi

# Helper: get expected value from expected-config.json
exp() {
  local path="$1" fallback="${2:--}"
  if [[ -n "$EXPECTED_CONFIG" ]]; then
    local val
    val=$(echo "$EXPECTED_CONFIG" | jq -r "$path // empty" 2>/dev/null)
    [[ -n "$val" && "$val" != "null" ]] && echo "$val" && return
  fi
  echo "$fallback"
}
exp_list() {
  local path="$1"
  if [[ -n "$EXPECTED_CONFIG" ]]; then
    echo "$EXPECTED_CONFIG" | jq -r "$path // [] | sort | join(\",\")" 2>/dev/null
  fi
}
ALLOW_ADDITIONAL=$(echo "${EXPECTED_CONFIG:-{}}" | jq -r '.allowAdditionalResources // false' 2>/dev/null)

API_VERSION="2025-05-01-preview"
ARM_BASE="https://management.azure.com/subscriptions/${SUB}/resourceGroups/${RG}/providers/Microsoft.App/agents/${AGENT}"

# Resolve agent endpoint
AGENT_JSON=$(az rest -m GET --url "${ARM_BASE}?api-version=${API_VERSION}" -o json 2>/dev/null || echo "{}")
ENDPOINT=$(echo "$AGENT_JSON" | jq -r '.properties.agentEndpoint // empty')
if [[ -z "$ENDPOINT" || "$ENDPOINT" == "null" ]]; then
  echo "FAIL: Could not resolve agent endpoint for ${AGENT} in ${RG}"
  exit 1
fi

TOKEN=$(az account get-access-token --resource https://azuresre.dev --query accessToken -o tsv 2>/dev/null)
if [[ -z "$TOKEN" ]]; then
  TOKEN=$(az account get-access-token --resource 59f0a04a-b322-4310-adc9-39ac41e9631e --query accessToken -o tsv 2>/dev/null)
fi
if [[ -z "$TOKEN" ]]; then
  echo "FAIL: Could not get data-plane token"
  exit 1
fi

dp_get() {
  local raw
  raw=$(curl -sS "$ENDPOINT$1" -H "Authorization: Bearer $TOKEN" 2>/dev/null)
  # Validate JSON; return empty object if response is HTML/error
  if echo "$raw" | jq -e 'type' >/dev/null 2>&1; then
    echo "$raw"
  else
    echo '{}'
  fi
}
arm_get() { az rest -m GET --url "${ARM_BASE}$1?api-version=${API_VERSION}" -o json 2>/dev/null || echo "{}"; }

PASS=0
FAIL=0
RESULTS=""

check() {
  local name="$1" actual="$2" expected="$3" mode="${4:-exact}"
  if [[ "$expected" == "-" ]]; then
    RESULTS="${RESULTS}\n  ${name}|${actual}|—|${GREEN}✅${NC}"
    PASS=$((PASS + 1))
  elif [[ "$mode" == "minimum" && "$actual" =~ ^[0-9]+$ && "$expected" =~ ^[0-9]+$ && "$actual" -ge "$expected" ]]; then
    RESULTS="${RESULTS}\n  ${name}|${actual}|≥${expected}|${GREEN}✅ PASS${NC}"
    PASS=$((PASS + 1))
  elif [[ "$mode" == "subset" ]]; then
    local missing="" item
    IFS=',' read -ra required_items <<< "$expected"
    for item in "${required_items[@]}"; do
      [[ -z "$item" ]] && continue
      if ! printf ',%s,' "$actual" | grep -Fq ",${item},"; then
        missing="${missing}${missing:+,}${item}"
      fi
    done
    if [[ -z "$missing" ]]; then
      RESULTS="${RESULTS}\n  ${name}|${actual}|includes ${expected}|${GREEN}✅ PASS${NC}"
      PASS=$((PASS + 1))
    else
      RESULTS="${RESULTS}\n  ${name}|${actual}|missing ${missing}|${RED}❌ FAIL${NC}"
      FAIL=$((FAIL + 1))
    fi
  elif [[ "$actual" == "$expected" ]]; then
    RESULTS="${RESULTS}\n  ${name}|${actual}|${expected}|${GREEN}✅ PASS${NC}"
    PASS=$((PASS + 1))
  else
    RESULTS="${RESULTS}\n  ${name}|${actual}|${expected}|${RED}❌ FAIL${NC}"
    FAIL=$((FAIL + 1))
  fi
}

COLLECTION_COUNT_MODE="exact"
COLLECTION_NAME_MODE="exact"
if [[ "$ALLOW_ADDITIONAL" == "true" ]]; then
  COLLECTION_COUNT_MODE="minimum"
  COLLECTION_NAME_MODE="subset"
fi

echo ""
echo -e "${BOLD}═══════════════════════════════════════════════════${NC}"
echo -e "  ${BOLD}SRE Agent Verification:${NC} ${CYAN}${AGENT}${NC}"
echo -e "  ${BOLD}Endpoint:${NC} ${CYAN}${ENDPOINT}${NC}"
echo -e "${BOLD}═══════════════════════════════════════════════════${NC}"
echo ""

# ── Agent properties ──
PROPS=$(echo "$AGENT_JSON" | jq -c '{
  accessLevel: .properties.actionConfiguration.accessLevel,
  mode: .properties.actionConfiguration.mode,
  upgradeChannel: .properties.upgradeChannel,
  modelProvider: .properties.defaultModel.provider,
  incidentPlatform: (.properties.incidentManagementConfiguration.type // "None"),
  experimentalSettings: (.properties.experimentalSettings | keys | sort | join(","))
}')
check "Agent exists" "yes" "yes"
check "Access level" "$(echo "$PROPS" | jq -r '.accessLevel')" "$(exp '.agent.accessLevel')"
check "Action mode" "$(echo "$PROPS" | jq -r '.mode')" "$(exp '.agent.actionMode')"
check "Upgrade channel" "$(echo "$PROPS" | jq -r '.upgradeChannel')" "$(exp '.agent.upgradeChannel')"
check "Model provider" "$(echo "$PROPS" | jq -r '.modelProvider')" "$(exp '.agent.defaultModelProvider')"
check "Incident platform" "$(echo "$PROPS" | jq -r '.incidentPlatform')" "$(exp '.agent.incidentPlatform')"

# ── Agent-to-agent connections ──
if [[ -n "$EXPECTED_CONFIG" && $(echo "$EXPECTED_CONFIG" | jq 'has("a2a-incoming") or has("a2a-outgoing")') == "true" ]]; then
  A2A_INCOMING=$(dp_get "/api/v2/a2a/incoming-connections")
  A2A_OUTGOING=$(dp_get "/api/v2/a2a/outgoing-connections")
  A2A_INCOMING_CT=$(echo "$A2A_INCOMING" | jq '(.value // []) | length' 2>/dev/null || echo 0)
  A2A_OUTGOING_CT=$(echo "$A2A_OUTGOING" | jq 'if type == "array" then length else 0 end' 2>/dev/null || echo 0)
  A2A_OUTGOING_HEALTHY=$(echo "$A2A_OUTGOING" | jq '[.[] | select(.enabled == true and .discovery.fetchedAt != null and .discovery.lastError == null)] | length' 2>/dev/null || echo 0)
  check "A2A enabled" "$(echo "$PROPS" | jq -r '.experimentalSettings | split(",") | index("EnableA2A") != null')" "true"
  check "A2A incoming" "$A2A_INCOMING_CT" "$(exp '."a2a-incoming"')"
  check "A2A outgoing" "$A2A_OUTGOING_CT" "$(exp '."a2a-outgoing"')"
  check "A2A outgoing healthy" "$A2A_OUTGOING_HEALTHY" "$(exp '."a2a-outgoing"')"
fi

# ── Connectors (ARM) ──
CONNECTORS=$(arm_get "/DataConnectors")
CONN_CT=$(echo "$CONNECTORS" | jq '[.value[] | select((.properties.dataConnectorType // "") | startswith("Knowledge") | not)] | length')
CONN_HEALTHY=$(echo "$CONNECTORS" | jq '[.value[] | select(((.properties.dataConnectorType // "") | startswith("Knowledge") | not) and .properties.provisioningState == "Succeeded")] | length')
CONN_ERRORED=$(echo "$CONNECTORS" | jq '[.value[] | select(((.properties.dataConnectorType // "") | startswith("Knowledge") | not) and .properties.provisioningState != "Succeeded" and .properties.provisioningState != "Running")] | length')
EXP_CONN_CT=$(exp '.connectors | length' "-")
check "Connectors (total)" "$CONN_CT" "$EXP_CONN_CT" "$COLLECTION_COUNT_MODE"
check "Connectors (healthy)" "$CONN_HEALTHY" "$CONN_CT"
# Show errored connectors explicitly
if [[ "$CONN_ERRORED" -gt 0 ]]; then
  ERRORED_LIST=$(echo "$CONNECTORS" | jq -r '.value[] | select(.properties.provisioningState != "Succeeded" and .properties.provisioningState != "Running") | "\(.name) (\(.properties.dataConnectorType)): \(.properties.provisioningState)"')
  RESULTS="${RESULTS}\n  ⚠ Errored connectors|${ERRORED_LIST}||${RED}❌ FAIL${NC}"
  FAIL=$((FAIL + 1))
fi
CONN_NAMES=$(echo "$CONNECTORS" | jq -r '.value[] | select((.properties.dataConnectorType // "") | startswith("Knowledge") | not) | .name' 2>/dev/null | sort | paste -sd, -)
EXP_CONN_NAMES=$(exp_list '.connectors[].name')
[[ -n "$EXP_CONN_NAMES" ]] && check "Connector names" "$CONN_NAMES" "$EXP_CONN_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Connector names|${CONN_NAMES}|—|"

# ── Knowledge Sources ──
ALL_DP_CONNECTORS=$(dp_get "/api/v2/extendedAgent/connectors")
KNOWLEDGE_NAMES=$(echo "$ALL_DP_CONNECTORS" | jq -r '(.value // .)[]? | select((.properties.dataConnectorType // "") | startswith("Knowledge")) | .name' 2>/dev/null | sort | paste -sd, -)
KNOWLEDGE_CT=$(awk -F, 'NF && $1 != "" {print NF; next} {print 0}' <<< "$KNOWLEDGE_NAMES")
EXP_KNOWLEDGE_CT=$(exp '.knowledgeSources | length' "-")
EXP_KNOWLEDGE_NAMES=$(exp_list '.knowledgeSources')
check "Knowledge Sources" "$KNOWLEDGE_CT" "$EXP_KNOWLEDGE_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_KNOWLEDGE_NAMES" ]] && check "Knowledge Source names" "$KNOWLEDGE_NAMES" "$EXP_KNOWLEDGE_NAMES" "$COLLECTION_NAME_MODE" || true

# ── Managed connectors (ConnectorV2) ──
MANAGED_CONNECTORS=$(dp_get "/api/v2/connectorV2/mcpservers")
MANAGED_CONN_CT=$(echo "$MANAGED_CONNECTORS" | jq '.value // [] | length')
MANAGED_CONN_NAMES=$(echo "$MANAGED_CONNECTORS" | jq -r '.value[]?.name' 2>/dev/null | sort | tr '\n' ',' | sed 's/,$//')
EXP_MANAGED_CONN_CT=$(exp '.managedConnectors | length' "-")
EXP_MANAGED_CONN_NAMES=$(exp_list '.managedConnectors')
check "Managed connectors" "$MANAGED_CONN_CT" "$EXP_MANAGED_CONN_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_MANAGED_CONN_NAMES" ]] && check "Managed connector names" "$MANAGED_CONN_NAMES" "$EXP_MANAGED_CONN_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Managed connector names|${MANAGED_CONN_NAMES}|—|"

# ── Skills ──
SKILLS=$(dp_get "/api/v1/extendedAgent/skills")
SKILL_CT=$(echo "$SKILLS" | jq 'if type == "array" then length elif .value then (.value | length) else 0 end' 2>/dev/null || echo 0)
SKILL_NAMES=$(echo "$SKILLS" | jq -r '(if type == "array" then . elif .value then .value else [] end)[].name' 2>/dev/null | sort | tr '\n' ', ' | sed 's/,$//')
EXP_SKILL_CT=$(exp '.skills | length' "-")
EXP_SKILL_NAMES=$(exp_list '.skills')
check "Skills" "$SKILL_CT" "$EXP_SKILL_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_SKILL_NAMES" ]] && check "Skill names" "$SKILL_NAMES" "$EXP_SKILL_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Skill names|${SKILL_NAMES}|—|"
if [[ -n "$EXPECTED_CONFIG" ]]; then
  while IFS= read -r skill_name; do
    [[ -z "$skill_name" ]] && continue
    SKILL_DETAIL=$(dp_get "/api/v2/extendedAgent/skills/$(printf %s "$skill_name" | jq -sRr @uri)")
    ACTUAL_SKILL_TOOLS=$(echo "$SKILL_DETAIL" | jq -r '.properties.tools // [] | sort | join(",")')
    EXPECTED_SKILL_TOOLS=$(echo "$EXPECTED_CONFIG" | jq -r --arg name "$skill_name" '.skillDetails[] | select(.name == $name) | .tools // [] | sort | join(",")')
    check "Skill tools (${skill_name})" "$ACTUAL_SKILL_TOOLS" "$EXPECTED_SKILL_TOOLS"
    if [[ $(echo "$EXPECTED_CONFIG" | jq -r --arg name "$skill_name" '.skillDetails[] | select(.name == $name) | .requireDescription // false') == "true" ]]; then
      [[ -n $(echo "$SKILL_DETAIL" | jq -r '.properties.description // empty') ]] && actual="present" || actual="missing"
      check "Skill description (${skill_name})" "$actual" "present"
    fi
    if [[ $(echo "$EXPECTED_CONFIG" | jq -r --arg name "$skill_name" '.skillDetails[] | select(.name == $name) | .requireContent // false') == "true" ]]; then
      [[ -n $(echo "$SKILL_DETAIL" | jq -r '.properties.skillContent // empty') ]] && actual="present" || actual="missing"
      check "Skill content (${skill_name})" "$actual" "present"
    fi
  done < <(echo "$EXPECTED_CONFIG" | jq -r '.skillDetails[]?.name')
fi

# ── Global tool permissions ──
if [[ -n "$EXPECTED_CONFIG" && $(echo "$EXPECTED_CONFIG" | jq 'has("toolPermissions")') == "true" ]]; then
  GLOBAL_SETTINGS=$(dp_get "/api/v2/agent/settings/global")
  for category in allow ask deny; do
    ACTUAL_PERMISSIONS=$(echo "$GLOBAL_SETTINGS" | jq -r --arg category "$category" '.permissions[$category] // [] | sort | join(",")')
    EXPECTED_PERMISSIONS=$(echo "$EXPECTED_CONFIG" | jq -r --arg category "$category" '.toolPermissions[$category] // [] | sort | join(",")')
    check "Tool policy (${category})" "$ACTUAL_PERMISSIONS" "$EXPECTED_PERMISSIONS"
  done
fi

# ── Subagents ──
SUBAGENTS=$(dp_get "/api/v2/extendedAgent/agents")
SA_CT=$(echo "$SUBAGENTS" | jq '.value | length' 2>/dev/null || echo 0)
SA_NAMES=$(echo "$SUBAGENTS" | jq -r '.value[].name' 2>/dev/null | sort | tr '\n' ', ' | sed 's/,$//')
EXP_SA_CT=$(exp '.subagents | length' "-")
EXP_SA_NAMES=$(exp_list '.subagents')
check "Subagents" "$SA_CT" "$EXP_SA_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_SA_NAMES" ]] && check "Subagent names" "$SA_NAMES" "$EXP_SA_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Subagent names|${SA_NAMES}|—|"

# ── Hooks ──
if ! HOOKS=$(curl -fsS --connect-timeout 10 --max-time 60 \
  "$ENDPOINT/api/v2/extendedAgent/hooks" -H "Authorization: Bearer ${TOKEN}"); then
  echo "FAIL: Could not read deployed hooks" >&2
  exit 1
fi
if ! echo "$HOOKS" | jq -e '
  (.value // .) | type == "array" and
  all(.[]; (.name | type == "string") and (.properties.eventType | type == "string"))
' >/dev/null; then
  echo "FAIL: Expected a deployed hook array with names and event types" >&2
  exit 1
fi
HOOK_CT=$(echo "$HOOKS" | jq '.value // . | if type == "array" then length else 0 end' 2>/dev/null || echo 0)
HOOK_NAMES=$(echo "$HOOKS" | jq -r '(.value // .)[].name' 2>/dev/null | sort | tr '\n' ', ' | sed 's/,$//')
EXP_HOOK_CT=$(exp '.hooks | length' "-")
EXP_HOOK_NAMES=$(exp_list '.hooks')
check "Hooks" "$HOOK_CT" "$EXP_HOOK_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_HOOK_NAMES" ]] && check "Hook names" "$HOOK_NAMES" "$EXP_HOOK_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Hook names|${HOOK_NAMES}|—|"

# The runtime parses event types case-insensitively; normalize before selecting.
PRETOOL_HOOKS=$(echo "$HOOKS" | jq -c '(.value // .)[] | select((.properties.eventType | gsub("^\\s+|\\s+$"; "") | ascii_downcase) == "pretooluse")')
if [[ -n "$PRETOOL_HOOKS" ]]; then
  if ! TOOLS=$(curl -fsS --connect-timeout 10 --max-time 60 \
    "$ENDPOINT/api/v2/agent/tools" -H "Authorization: Bearer ${TOKEN}"); then
    echo "FAIL: Could not read the Agent tool inventory" >&2
    exit 1
  fi
  if ! echo "$TOOLS" | jq -e '
    (.data | type == "array") and
    all(.data[]; (.name | type == "string" and length > 0) and (.enabled | type == "boolean"))
  ' >/dev/null; then
    echo "FAIL: Expected the Agent tool inventory with data[].name and data[].enabled" >&2
    exit 1
  fi
  while IFS= read -r hook; do
    hook_name=$(echo "$hook" | jq -r '.name')
    matcher=$(echo "$hook" | jq -r '.properties.hook.matcher // empty')
    if ! echo "$hook" | jq -e '.properties.hook.matcher | type == "string"' >/dev/null; then
      matched="invalid matcher"
    elif [[ -z "${matcher//[[:space:]]/}" ]]; then
      matched="missing matcher"
    elif ! matched=$(echo "$TOOLS" | jq --arg matcher "$matcher" '
      [.data[] | select(.enabled) |
        select(if $matcher == "*" then true else (.name | test("^(" + $matcher + ")$")) end)] | length
    '); then
      matched="invalid matcher"
    fi
    check "Hook matcher (${hook_name})" "$matched" "1" "minimum"
  done <<< "$PRETOOL_HOOKS"
fi

# ── Common Prompts ──
PROMPTS=$(dp_get "/api/v2/extendedAgent/commonprompts")
PROMPT_CT=$(echo "$PROMPTS" | jq '.value // . | if type == "array" then length else 0 end' 2>/dev/null || echo 0)
PROMPT_NAMES=$(echo "$PROMPTS" | jq -r '(.value // .)[].name' 2>/dev/null | sort | tr '\n' ', ' | sed 's/,$//')
EXP_PROMPT_CT=$(exp '.commonPrompts | length' "-")
EXP_PROMPT_NAMES=$(exp_list '.commonPrompts')
check "Common Prompts" "$PROMPT_CT" "$EXP_PROMPT_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_PROMPT_NAMES" ]] && check "Prompt names" "$PROMPT_NAMES" "$EXP_PROMPT_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Prompt names|${PROMPT_NAMES}|—|"

# ── Scheduled Tasks ──
TASKS=$(dp_get "/api/v2/extendedAgent/scheduledtasks")
TASK_CT=$(echo "$TASKS" | jq '(.value // .) | if type == "array" then length else 0 end' 2>/dev/null || echo 0)
TASK_UNIQUE=$(echo "$TASKS" | jq '[(.value // .)[].name] | unique | length' 2>/dev/null || echo 0)
TASK_NAMES=$(echo "$TASKS" | jq -r '[(.value // .)[].name] | unique | sort | join(",")' 2>/dev/null)
EXP_TASK_CT=$(exp '.scheduledTasks | length' "-")
EXP_TASK_NAMES=$(exp_list '.scheduledTasks')
check "Scheduled Tasks (unique)" "$TASK_UNIQUE" "$EXP_TASK_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_TASK_NAMES" ]] && check "Task names" "$TASK_NAMES" "$EXP_TASK_NAMES" "$COLLECTION_NAME_MODE" || true
[[ "$TASK_CT" != "$TASK_UNIQUE" ]] && RESULTS="${RESULTS}\n  ⚠️  Duplicates|${TASK_CT} total, ${TASK_UNIQUE} unique|—|"

# ── Response Plans (Incident Filters) ──
FILTERS=$(dp_get "/api/v2/extendedAgent/incidentFilters")
FILTER_CT=$(echo "$FILTERS" | jq '(.value // .) | if type == "array" then length else 0 end' 2>/dev/null || echo 0)
FILTER_NAMES=$(echo "$FILTERS" | jq -r '(.value // .)[].name' 2>/dev/null | sort | paste -sd, -)
EXP_FILTER_CT=$(exp '.responsePlans | length' "-")
EXP_FILTER_NAMES=$(exp_list '.responsePlans[].name')
check "Response Plans" "$FILTER_CT" "$EXP_FILTER_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_FILTER_NAMES" ]] && check "Filter names" "$FILTER_NAMES" "$EXP_FILTER_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Filter names|${FILTER_NAMES}|—|"

# ── GitHub ──
GH_STATUS=$(dp_get "/api/v2/github/domains")
GH_CONFIGURED=$(echo "$GH_STATUS" | jq -r 'if ((.values // []) | length) > 0 then true else false end' 2>/dev/null)
check "GitHub OAuth" "$GH_CONFIGURED" "-"

# ── Repos ──
REPOS=$(dp_get "/api/v2/repos")
REPO_CT=$(echo "$REPOS" | jq '.value // . | if type == "array" then length else 0 end' 2>/dev/null || echo 0)
REPO_NAMES=$(echo "$REPOS" | jq -r '(.value // .)[].name' 2>/dev/null | sort | tr '\n' ', ' | sed 's/,$//')
EXP_REPO_CT=$(exp '.repos | length' "-")
EXP_REPO_NAMES=$(exp_list '.repos')
check "Repos" "$REPO_CT" "$EXP_REPO_CT" "$COLLECTION_COUNT_MODE"
[[ -n "$EXP_REPO_NAMES" ]] && check "Repo names" "$REPO_NAMES" "$EXP_REPO_NAMES" "$COLLECTION_NAME_MODE" || RESULTS="${RESULTS}\n  Repo names|${REPO_NAMES}|—|"
if [[ -n "$EXPECTED_CONFIG" ]]; then
  while IFS=$'\t' read -r repo_name expected_branch; do
    [[ -z "$repo_name" ]] && continue
    actual_branch=$(echo "$REPOS" | jq -r --arg name "$repo_name" '(.value // .)[] | select(.name == $name) | .properties.branch // empty')
    check "Repo branch (${repo_name})" "$actual_branch" "$expected_branch"
  done < <(echo "$EXPECTED_CONFIG" | jq -r '.repoBranches // {} | to_entries[] | [.key, .value] | @tsv')
fi

# ── Print results ──
echo ""
printf "  ${BOLD}%-25s %-10s %-10s %s${NC}\n" "Check" "Actual" "Expected" "Result"
printf "  %-25s %-10s %-10s %s\n" "─────────────────────────" "──────────" "──────────" "──────"
echo -e "$RESULTS" | while IFS='|' read -r name actual expected result; do
  [[ -z "$name" ]] && continue
  printf "  %-25s %-10s %-10s %b\n" "$name" "$actual" "$expected" "$result"
done

echo ""
echo -e "${BOLD}═══════════════════════════════════════════════════${NC}"
if [[ "$FAIL" -gt 0 ]]; then
  echo -e "  Results: ${GREEN}${PASS} passed${NC}, ${RED}${FAIL} failed${NC}"
else
  echo -e "  Results: ${GREEN}${PASS} passed${NC}, ${FAIL} failed"
fi
echo -e "  Portal:  ${CYAN}https://sre.azure.com/#/agent/${SUB}/${RG}/${AGENT}${NC}"
echo -e "${BOLD}═══════════════════════════════════════════════════${NC}"
echo ""

[[ "$FAIL" -gt 0 ]] && exit 1
exit 0
