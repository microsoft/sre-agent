#!/usr/bin/env bash
# assemble-agent.sh — Reconstruct deploy-ready files from exported directory layout.
#
# Reads the structured directory produced by export-agent.sh and assembles:
#   <dir>.parameters.json  — Bicep-deployable (for deploy.sh)
#   <dir>.extras.json      — Data-plane config (for apply-extras.sh)
#
# Usage:
#   ./assemble-agent.sh <export-directory> [--secrets <env-file>]
#   ./assemble-agent.sh my-agent-export
#   ./assemble-agent.sh my-agent-export --secrets connectors.secrets.env
#
# The directory must contain agent.json. All other files are optional.
# File references in config/ JSONs (paths to .md files) are resolved inline.

set -euo pipefail

usage() {
  cat <<EOF
Usage: $0 <export-directory> [options]

Required:
  <export-directory>     Directory created by export-agent.sh

Options:
  --secrets <file>       Secrets env file (default: <dir>/connectors.secrets.env)
  --output <prefix>      Output file prefix (default: <dir>)
  -h, --help             Show this help
EOF
  exit "${1:-0}"
}

DIR="" SECRETS="" OUT_PREFIX=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --secrets)  SECRETS="$2"; shift 2 ;;
    --output)   OUT_PREFIX="$2"; shift 2 ;;
    -h|--help)  usage 0 ;;
    -*)         echo "Unknown option: $1" >&2; usage 1 ;;
    *)          DIR="$1"; shift ;;
  esac
done

[[ -n "$DIR" ]] || { echo "Error: export directory required" >&2; usage 1; }
[[ -d "$DIR" ]] || { echo "Error: directory not found: $DIR" >&2; exit 1; }
[[ -f "${DIR}/agent.json" ]] || { echo "Error: ${DIR}/agent.json not found" >&2; exit 1; }
command -v jq >/dev/null || { echo "Error: jq is required" >&2; exit 1; }

[[ -n "$OUT_PREFIX" ]] || OUT_PREFIX="$DIR"
[[ -n "$SECRETS" ]] || SECRETS="${DIR}/connectors.secrets.env"

PARAMS_FILE="${OUT_PREFIX}.parameters.json"
EXTRAS_FILE="${OUT_PREFIX}.extras.json"

_log()  { echo "  $*"; }
_info() { echo "── $* ──"; }

# ── Load secrets into env vars (for connector token substitution) ──
if [[ -f "$SECRETS" ]]; then
  _info "Loading secrets from ${SECRETS}"
  set -a
  # shellcheck disable=SC1090
  source "$SECRETS"
  set +a
fi

# ── Helper: resolve file references in JSON ──
# Config JSONs use relative paths like "skills/my-skill.md" for content fields.
# This function reads the file and inlines its content.
resolve_file_refs() {
  local json="$1" base_dir="$2"
  python3 -c "
import json, sys, os
base = '$base_dir'
data = json.loads('''$json''') if isinstance('''$json''', str) else json.load(sys.stdin)
def resolve(obj):
    if isinstance(obj, str):
        # Check if it's a relative path to a file in config/
        for prefix in ['skills/', 'subagents/', 'common-prompts/']:
            if obj.startswith(prefix) and obj.endswith(('.md', '.txt')):
                for config_base in ['config']:
                    path = os.path.join(base, config_base, obj)
                    if os.path.isfile(path):
                        with open(path) as f:
                            return f.read()
        # Also handle _file: prefix (legacy)
        if obj.startswith('_file:'):
            path = os.path.join(base, obj[6:])
            if os.path.isfile(path):
                with open(path) as f:
                    return f.read()
        return obj
    elif isinstance(obj, dict):
        return {k: resolve(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [resolve(v) for v in obj]
    return obj
print(json.dumps(resolve(data)))
" 2>/dev/null || echo "$json"
}

# ── Helper: collect all YAML (or JSON) files from a config subdirectory into a JSON array ──
# Reads from config/ and automations/
collect_config() {
  local subdir="$1"
  local result="[]"
  local _item_tmp="${TMPDIR:-/tmp}/.assemble-item.$$"
  trap 'rm -f "${TMPDIR:-/tmp}/.assemble-item.$$"' RETURN
  for base in "${DIR}/config" "${DIR}/automations"; do
    local full="${base}/${subdir}"
    if [[ -d "$full" ]]; then
      local items="[]"
      # Read YAML files
      for f in "${full}"/*.yaml "${full}"/*.yml; do
        [[ -f "$f" ]] || continue
        local item
        item=$(python3 -c "
import sys, yaml, json
with open('$f') as fh:
    data = yaml.safe_load(fh)
print(json.dumps(data))
" 2>/dev/null) || continue
        # Pass the item via a file, not argv: Linux caps one argument at MAX_ARG_STRLEN
        # (128 KiB) and a large subagent or tool definition exceeds it. Without the guard
        # below a failure here emptied "$items", silently dropping every sibling too.
        printf '%s' "$item" > "$_item_tmp"
        items=$(echo "$items" | jq -c --slurpfile i "$_item_tmp" '. + $i') || {
          echo "  warning: could not append $(basename "$f")" >&2; continue; }
      done
      # Also read JSON files (for backward compat)
      for f in "${full}"/*.json; do
        [[ -f "$f" ]] || continue
        local item
        item=$(cat "$f") || continue
        printf '%s' "$item" > "$_item_tmp"
        items=$(echo "$items" | jq -c --slurpfile i "$_item_tmp" '. + $i' 2>/dev/null) || continue
      done
      result=$(echo "$result" "$items" | jq -sc 'add // []')
    fi
  done
  echo "$result"
}

# ── Helper: substitute env vars in connector JSON ──
resolve_env_vars() {
  local json="$1"
  echo "$json" | python3 -c "
import json, sys, os, re
data = json.load(sys.stdin)
def sub(obj):
    if isinstance(obj, str):
        return re.sub(r'\\\$\{(\w+)\}', lambda m: os.environ.get(m.group(1), m.group(0)), obj)
    elif isinstance(obj, dict):
        return {k: sub(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [sub(v) for v in obj]
    return obj
print(json.dumps(sub(data)))
" 2>/dev/null || echo "$json"
}

# ═══════ Read agent.json ═══════

_info "Reading agent.json"
AGENT_JSON=$(cat "${DIR}/agent.json")

AGENT_NAME=$(echo "$AGENT_JSON"  | jq -r '.identity.agentName')
AGENT_RG=$(echo "$AGENT_JSON"    | jq -r '.identity.resourceGroup')
AGENT_SUB=$(echo "$AGENT_JSON"   | jq -r '.identity.subscription // ""')
AGENT_LOC=$(echo "$AGENT_JSON"   | jq -r '.identity.location')
TARGET_RGS=$(echo "$AGENT_JSON"  | jq -c 'if .identity.targetResourceGroups | type == "array" then .identity.targetResourceGroups elif .identity.targetResourceGroups | type == "string" and length > 0 then [.identity.targetResourceGroups | split(",")[] | gsub("^\\s+|\\s+$"; "")] else [] end')
ACCESS=$(echo "$AGENT_JSON"      | jq -r '.access.accessLevel')
ACTION=$(echo "$AGENT_JSON"      | jq -r '.access.actionMode')
TOGGLES=$(echo "$AGENT_JSON"     | jq -c '.toggles // {}')
UPGRADE_CHANNEL=$(echo "$AGENT_JSON" | jq -r '.upgradeChannel // "Preview"')
MODEL_PROVIDER=$(echo "$AGENT_JSON"  | jq -r '.defaultModelProvider // "Anthropic"')
case "$MODEL_PROVIDER" in
  "Azure OpenAI"|"azure openai"|"AzureOpenAI") MODEL_PROVIDER="MicrosoftFoundry" ;;
esac
MONTHLY_LIMIT=$(echo "$AGENT_JSON"   | jq -r '.monthlyAgentUnitLimit // 10000')
TAGS=$(echo "$AGENT_JSON"            | jq -c '.tags // {}')
EXISTING_UAMI=$(echo "$AGENT_JSON"   | jq -r '.existingUamiId // ""')
EXISTING_AI=$(echo "$AGENT_JSON"    | jq -r '.existingAgentAppInsightsId // ""')

# ── Network configuration ──
NET_TYPE=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.type // "unrestricted"' | tr '[:upper:]' '[:lower:]')
NET_SUBNET_ID=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.subnetId // ""')
NET_RG=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.resourceGroup // ""')
NET_VNET=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.vnetName // ""')
NET_SUBNET_NAME=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.subnetName // "agent-subnet"')
NET_SUBNET_PREFIX=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.subnetPrefix // "10.2.0.0/28"')
NET_ALLOWED_HOSTS=$(echo "$AGENT_JSON" | jq -c '.networkConfiguration.allowedHosts // []')
NET_ALLOWED_REGISTRIES=$(echo "$AGENT_JSON" | jq -c '.networkConfiguration.allowedRegistries // []')
NET_ALLOWED_CODE_REPOS=$(echo "$AGENT_JSON" | jq -c '.networkConfiguration.allowedCodeRepositories // []')
NET_ALLOW_MCP=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.allowHttpMcpServerNetworkAccess // true')
NET_PRIVATE_DNS=$(echo "$AGENT_JSON" | jq -r '.networkConfiguration.usePrivateDnsResolution // false')

# Map type to Bicep egressMode
case "$NET_TYPE" in
  vnet|azurevnet) EGRESS_MODE="AzureVNet" ;;
  limited)        EGRESS_MODE="Limited" ;;
  *)              EGRESS_MODE="Unrestricted" ;;
esac

# If broken-out VNet fields provided (not subnetId), resolve to full subnet ID
if [[ -z "$NET_SUBNET_ID" && -n "$NET_VNET" && -n "$NET_RG" ]]; then
  NET_SUBNET_ID="/subscriptions/${AGENT_SUB}/resourceGroups/${NET_RG}/providers/Microsoft.Network/virtualNetworks/${NET_VNET}/subnets/${NET_SUBNET_NAME}"
fi

_log "Agent: ${AGENT_NAME} (${AGENT_LOC}, ${AGENT_RG})"

# ═══════ Read connectors.json ═══════

_info "Reading connectors.json"
CONNECTORS="[]"
CONNECTOR_TOGGLES="{}"
if [[ -f "${DIR}/connectors.json" ]]; then
  RAW_CONN=$(resolve_env_vars "$(cat "${DIR}/connectors.json")")
  # connectors.json can be an array (legacy) or object { toggles, connectors }
  if echo "$RAW_CONN" | jq -e 'type == "array"' >/dev/null 2>&1; then
    CONNECTORS="$RAW_CONN"
  else
    CONNECTOR_TOGGLES=$(echo "$RAW_CONN" | jq -c '.toggles // {}')
    CONNECTORS=$(echo "$RAW_CONN" | jq -c '.connectors // []')
  fi
  _log "$(echo "$CONNECTORS" | jq 'length') connector(s) from connectors.json"
fi

_log "Total: $(echo "$CONNECTORS" | jq 'length') connector(s)"

# ═══════ Read config/ ═══════

_info "Assembling config/"

# Skills — read JSON, resolve .md file references
RAW_SKILLS=$(collect_config "skills")
SKILLS=$(resolve_file_refs "$RAW_SKILLS" "$DIR")
_log "skills: $(echo "$SKILLS" | jq 'length')"

# Subagents — read JSON, resolve .md file references
RAW_SUBAGENTS=$(collect_config "subagents")
SUBAGENTS=$(resolve_file_refs "$RAW_SUBAGENTS" "$DIR")
_log "subagents: $(echo "$SUBAGENTS" | jq 'length')"

# Simple config arrays (no file refs needed)
TOOLS=$(collect_config "tools")
_log "tools: $(echo "$TOOLS" | jq 'length')"

HOOKS=$(collect_config "hooks")
if echo "$TOGGLES" | jq -e '.enableDenyProdDeletesHook == true' >/dev/null; then
  if ! echo "$HOOKS" | jq -e 'any(.[]; (.metadata.name // .name) == "deny-prod-deletes")' >/dev/null; then
    DEFAULT_HOOK_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/defaults/hooks/deny-prod-deletes.yaml"
    if command -v cygpath >/dev/null 2>&1; then DEFAULT_HOOK_PATH="$(cygpath -m "$DEFAULT_HOOK_PATH")"; fi
    DEFAULT_HOOK=$(python3 -c 'import json,sys,yaml; print(json.dumps(yaml.safe_load(open(sys.argv[1], encoding="utf-8"))))' "$DEFAULT_HOOK_PATH")
    HOOKS=$(echo "$HOOKS" | jq -c --argjson hook "$DEFAULT_HOOK" '. + [$hook]')
    _log "enableDenyProdDeletesHook is deprecated; added config hook deny-prod-deletes from defaults. Move it to config/hooks."
  fi
fi
_log "hooks: $(echo "$HOOKS" | jq 'length')"

RAW_PROMPTS=$(collect_config "common-prompts")
COMMON_PROMPTS=$(resolve_file_refs "$RAW_PROMPTS" "$DIR")
_log "common-prompts: $(echo "$COMMON_PROMPTS" | jq 'length')"

SCHEDULED_TASKS=$(collect_config "scheduled-tasks")
_log "scheduled-tasks: $(echo "$SCHEDULED_TASKS" | jq 'length')"

INCIDENT_FILTERS=$(collect_config "incident-filters")
_log "incident-filters: $(echo "$INCIDENT_FILTERS" | jq 'length')"

HTTP_TRIGGERS=$(collect_config "http-triggers")
_log "http-triggers: $(echo "$HTTP_TRIGGERS" | jq 'length')"

PLUGIN_CONFIGS=$(collect_config "plugin-configs")
_log "plugin-configs: $(echo "$PLUGIN_CONFIGS" | jq 'length')"

INCIDENT_PLATFORMS=$(resolve_env_vars "$(collect_config "incident-platforms")")
_log "incident-platforms: $(echo "$INCIDENT_PLATFORMS" | jq 'length')"

REPOS=$(collect_config "repos")
_log "repos: $(echo "$REPOS" | jq 'length')"

# Tool permissions — single file (not a collection)
TOOL_PERMISSIONS='{}'
if [[ -f "${DIR}/tool-permissions.json" ]]; then
  TOOL_PERMISSIONS=$(cat "${DIR}/tool-permissions.json")
  _log "tool-permissions: loaded"
fi

# GitHub domains (BYO App / PAT auth) — config/github-domains/*.yaml
GITHUB_DOMAINS=$(resolve_env_vars "$(collect_config "github-domains")")
_log "github-domains: $(echo "$GITHUB_DOMAINS" | jq 'length')"

# ConnectorV2 (Jira, Slack, etc.) — config/connectorv2/*.yaml
CONNECTORV2=$(collect_config "connectorv2")
_log "connectorv2: $(echo "$CONNECTORV2" | jq 'length')"

MARKETPLACES="[]"
[[ -d "${DIR}/config/plugins/marketplaces" ]] && MARKETPLACES=$(collect_config "plugins/marketplaces")
INSTALLATIONS="[]"
[[ -d "${DIR}/config/plugins/installations" ]] && INSTALLATIONS=$(collect_config "plugins/installations")

# ═══════ Read data/ ═══════

_info "Reading data/"

KNOWLEDGE="[]"
[[ -f "${DIR}/data/knowledge.json" ]] && KNOWLEDGE=$(cat "${DIR}/data/knowledge.json")
KNOWLEDGE_ITEMS="[]"
[[ -f "${DIR}/data/knowledge-items.json" ]] && KNOWLEDGE_ITEMS=$(cat "${DIR}/data/knowledge-items.json")
SYNTH_KNOWLEDGE="[]"
SYNTH_KNOWLEDGE_DIR=""
[[ -f "${DIR}/data/synthesized-knowledge.json" ]] && SYNTH_KNOWLEDGE=$(cat "${DIR}/data/synthesized-knowledge.json")
# Discover synthesized knowledge files on disk
if [[ -d "${DIR}/data/synthesized-knowledge" ]]; then
  SYNTH_DIR_ABS="$(cd "${DIR}/data/synthesized-knowledge" && pwd)"
  SK_COUNT=$(find "$SYNTH_DIR_ABS" -type f ! -name '.*' | wc -l | tr -d ' ')
  if [[ "$SK_COUNT" -gt 0 ]]; then
    SYNTH_KNOWLEDGE_DIR="$SYNTH_DIR_ABS"
    _log "Found ${SK_COUNT} synthesized knowledge file(s) in data/synthesized-knowledge/"
  fi
fi
REPO_INSTRUCTIONS="[]"
[[ -f "${DIR}/data/repo-instructions.json" ]] && REPO_INSTRUCTIONS=$(cat "${DIR}/data/repo-instructions.json")

# Auto-discover .md files in data/, data/knowledge/, data/session-insights/ → knowledgeItems
# Deployed via data-plane PUT /api/v2/extendedAgent/connectors/{name} as KnowledgeItem.
# Session insights from a prior agent are made available as knowledge items on the new agent.
MD_FILES=$(find "${DIR}/data" -maxdepth 1 -name "*.md" -type f 2>/dev/null || true; \
           find "${DIR}/data/knowledge" -maxdepth 1 -name "*.md" -type f 2>/dev/null || true; \
           find "${DIR}/data/session-insights" -maxdepth 1 -name "*.md" -type f 2>/dev/null || true)
if [[ -n "$MD_FILES" ]]; then
  MD_COUNT=$(echo "$MD_FILES" | wc -l | tr -d ' ')
  _log "Found ${MD_COUNT} knowledge .md file(s) in data/"
  for mdf in $MD_FILES; do
    fname=$(basename "$mdf")
    content=$(cat "$mdf")
    KNOWLEDGE_ITEMS=$(echo "$KNOWLEDGE_ITEMS" | jq --arg name "$fname" --arg content "$content" \
      '. + [{"name": $name, "type": "KnowledgeText", "content": $content}]')
  done
fi

_log "knowledge: $(echo "$KNOWLEDGE" | jq 'length'), items: $(echo "$KNOWLEDGE_ITEMS" | jq 'length')"

# ═══════ Write parameters.json (Bicep) ═══════

_info "Writing ${PARAMS_FILE}"

# Hand the large collections to jq through files rather than argv. A real agent exceeds
# both MAX_ARG_STRLEN (128 KiB per argument) and ARG_MAX for the whole command line.
_param_dir="$(mktemp -d)"
trap 'rm -rf "$_param_dir"' EXIT
printf '%s' "$TOOLS" > "$_param_dir/tools.json"
printf '%s' "$SKILLS" > "$_param_dir/skills.json"
printf '%s' "$SUBAGENTS" > "$_param_dir/subagents.json"
printf '%s' "$CONNECTORS" > "$_param_dir/connectors.json"
printf '%s' "$SCHEDULED_TASKS" > "$_param_dir/scheduledTasks.json"
printf '%s' "$INCIDENT_FILTERS" > "$_param_dir/incidentFilters.json"
printf '%s' "$COMMON_PROMPTS" > "$_param_dir/commonPrompts.json"
printf '%s' "$PLUGIN_CONFIGS" > "$_param_dir/pluginConfigs.json"

jq -n \
  --arg agent "$AGENT_NAME" \
  --arg rg "$AGENT_RG" \
  --arg loc "$AGENT_LOC" \
  --arg access "$ACCESS" \
  --arg action "$ACTION" \
  --arg upgradeChannel "$UPGRADE_CHANNEL" \
  --arg modelProvider "$MODEL_PROVIDER" \
  --argjson monthlyLimit "$MONTHLY_LIMIT" \
  --argjson tags "$TAGS" \
  --arg existingUami "$EXISTING_UAMI" \
  --arg existingAi "$EXISTING_AI" \
  --arg vnetSubnetId "$NET_SUBNET_ID" \
  --arg egressMode "$EGRESS_MODE" \
  --argjson allowedHosts "$NET_ALLOWED_HOSTS" \
  --argjson allowedRegistries "$NET_ALLOWED_REGISTRIES" \
  --argjson allowedCodeRepositories "$NET_ALLOWED_CODE_REPOS" \
  --argjson allowMcp "$NET_ALLOW_MCP" \
  --argjson privateDns "$NET_PRIVATE_DNS" \
  --argjson targetRgs "$TARGET_RGS" \
  --argjson toggles "$TOGGLES" \
  --argjson ctog "$CONNECTOR_TOGGLES" \
  --slurpfile connectors "$_param_dir/connectors.json" \
  --slurpfile tools "$_param_dir/tools.json" \
  --slurpfile skills "$_param_dir/skills.json" \
  --slurpfile subagents "$_param_dir/subagents.json" \
  --slurpfile scheduledTasks "$_param_dir/scheduledTasks.json" \
  --slurpfile incidentFilters "$_param_dir/incidentFilters.json" \
  --slurpfile commonPrompts "$_param_dir/commonPrompts.json" \
  --slurpfile pluginConfigs "$_param_dir/pluginConfigs.json" \
  '{
    "$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
    "contentVersion": "1.0.0.0",
    "parameters": {
      "agentName":                     { "value": $agent },
      "agentResourceGroupName":        { "value": $rg },
      "location":                      { "value": $loc },
      "targetResourceGroups":          { "value": $targetRgs },
      "accessLevel":                   { "value": $access },
      "actionMode":                    { "value": $action },
      "upgradeChannel":                { "value": $upgradeChannel },
      "defaultModelProvider":          { "value": $modelProvider },
      "monthlyAgentUnitLimit":         { "value": $monthlyLimit },
      "tags":                            { "value": $tags },
      "existingManagedIdentityId":     { "value": $existingUami },
      "existingAgentAppInsightsId":    { "value": $existingAi },
      "vnetSubnetId":                  { "value": $vnetSubnetId },
      "egressMode":                    { "value": $egressMode },
      "allowedHosts":                  { "value": $allowedHosts },
      "allowedRegistries":             { "value": $allowedRegistries },
      "allowedCodeRepositories":       { "value": $allowedCodeRepositories },
      "allowHttpMcpServerNetworkAccess": { "value": $allowMcp },
      "usePrivateDnsResolution":       { "value": $privateDns },
      "enableAppInsightsConnector":    { "value": ($ctog.enableAppInsightsConnector // false) },
      "appInsightsResourceId":         { "value": ($ctog.appInsightsResourceId // "") },
      "appInsightsAppId":              { "value": ($ctog.appInsightsAppId // "") },
      "enableLogAnalyticsConnector":   { "value": ($ctog.enableLogAnalyticsConnector // false) },
      "lawResourceId":                 { "value": ($ctog.lawResourceId // "") },
      "enableAzureMonitorConnector":   { "value": ($ctog.enableAzureMonitorConnector // false) },
      "azureMonitorLookbackDays":      { "value": ($ctog.azureMonitorLookbackDays // 7) },
      "enableDailyHealthCheckTask":    { "value": ($toggles.enableDailyHealthCheckTask // false) },
      "enableDenyProdDeletesHook":     { "value": ($toggles.enableDenyProdDeletesHook // false) },
      "enableSafetyRulesPrompt":       { "value": ($toggles.enableSafetyRulesPrompt // false) },
      "enableWebhookBridge":           { "value": ($toggles.enableWebhookBridge // false) },
      "webhookBridgeTriggerUrl":       { "value": ($toggles.webhookBridgeTriggerUrl // "") },
      "connectors":                    { "value": [$connectors[0][] | select(.properties.dataConnectorType != "KnowledgeFile")] },
      "tools":                         { "value": [] },
      "skills":                        { "value": [] },
      "subagents":                     { "value": [] },
      "scheduledTasks":                { "value": [] },
      "incidentFilters":               { "value": [] },
      "commonPrompts":                 { "value": [] },
      "pluginConfigs":                 { "value": [] }
    }
  }' > "$PARAMS_FILE"

_log "Wrote $(wc -c < "$PARAMS_FILE" | tr -d ' ') bytes"

# ═══════ Write extras.json (data-plane) ═══════

_info "Writing ${EXTRAS_FILE}"

printf '%s' "$REPOS" > "$_param_dir/x_repos.json"
printf '%s' "$INCIDENT_PLATFORMS" > "$_param_dir/x_incidentPlatforms.json"
printf '%s' "$HOOKS" > "$_param_dir/x_hooks.json"
printf '%s' "$HTTP_TRIGGERS" > "$_param_dir/x_httpTriggers.json"
printf '%s' "$KNOWLEDGE" > "$_param_dir/x_knowledge.json"
printf '%s' "$KNOWLEDGE_ITEMS" > "$_param_dir/x_knowledgeItems.json"
printf '%s' "$SYNTH_KNOWLEDGE" > "$_param_dir/x_synthesizedKnowledge.json"
printf '%s' "$REPO_INSTRUCTIONS" > "$_param_dir/x_repoInstructions.json"
printf '%s' "$MARKETPLACES" > "$_param_dir/x_marketplaces.json"
printf '%s' "$INSTALLATIONS" > "$_param_dir/x_installations.json"
printf '%s' "$TOOL_PERMISSIONS" > "$_param_dir/x_toolPermissions.json"
printf '%s' "$GITHUB_DOMAINS" > "$_param_dir/x_githubDomains.json"
printf '%s' "$CONNECTORV2" > "$_param_dir/x_connectorV2.json"

jq -n \
  --slurpfile repos "$_param_dir/x_repos.json" \
  --slurpfile incidentPlatforms "$_param_dir/x_incidentPlatforms.json" \
  --slurpfile incidentFilters "$_param_dir/incidentFilters.json" \
  --slurpfile scheduledTasks "$_param_dir/scheduledTasks.json" \
  --slurpfile hooks "$_param_dir/x_hooks.json" \
  --slurpfile commonPrompts "$_param_dir/commonPrompts.json" \
  --slurpfile httpTriggers "$_param_dir/x_httpTriggers.json" \
  --slurpfile knowledge "$_param_dir/x_knowledge.json" \
  --slurpfile knowledgeItems "$_param_dir/x_knowledgeItems.json" \
  --slurpfile synthesizedKnowledge "$_param_dir/x_synthesizedKnowledge.json" \
  --arg synthesizedKnowledgeDir "$SYNTH_KNOWLEDGE_DIR" \
  --slurpfile repoInstructions "$_param_dir/x_repoInstructions.json" \
  --slurpfile marketplaces "$_param_dir/x_marketplaces.json" \
  --slurpfile installations "$_param_dir/x_installations.json" \
  --slurpfile connectors "$_param_dir/connectors.json" \
  --slurpfile skills "$_param_dir/skills.json" \
  --slurpfile subagents "$_param_dir/subagents.json" \
  --slurpfile tools "$_param_dir/tools.json" \
  --slurpfile pluginConfigs "$_param_dir/pluginConfigs.json" \
  --slurpfile toolPermissions "$_param_dir/x_toolPermissions.json" \
  --slurpfile githubDomains "$_param_dir/x_githubDomains.json" \
  --slurpfile connectorV2 "$_param_dir/x_connectorV2.json" \
  '{
    "repos": $repos[0],
    "incidentPlatforms": $incidentPlatforms[0],
    "incidentFilters": $incidentFilters[0],
    "scheduledTasks": $scheduledTasks[0],
    "hooks": [($hooks[0] // [])[] | {name: (.metadata.name // .name), type: (.type // "GlobalHook"), tags: (.tags // []), properties: (.spec // .properties // {})}],
    "commonPrompts": [($commonPrompts[0] // [])[] | {name: (.metadata.name // .name), type: (.type // "CommonPrompt"), tags: (.tags // []), properties: (.spec // .properties // {})}],
    "httpTriggers": $httpTriggers[0],
    "knowledge": $knowledge[0],
    "knowledgeItems": $knowledgeItems[0],
    "synthesizedKnowledge": $synthesizedKnowledge[0],
    "synthesizedKnowledgeDir": $synthesizedKnowledgeDir,
    "repoInstructions": $repoInstructions[0],
    "plugins": {
      "marketplaces": $marketplaces[0],
      "installations": $installations[0]
    },
    "connectors": [$connectors[0][] | select(.properties.dataConnectorType == "Mcp")],
    "skills": $skills[0],
    "subagents": $subagents[0],
    "tools": $tools[0],
    "pluginConfigs": [($pluginConfigs[0] // [])[] | {name: (.metadata.name // .name), type: (.type // "Plugin"), tags: (.tags // []), properties: (.spec // .properties // {})}],
    "toolPermissions": $toolPermissions[0],
    "githubDomains": $githubDomains[0],
    "connectorV2": $connectorV2[0]
  }' > "$EXTRAS_FILE"

# Merge admin settings if present (adminUsers for cross-tenant access)
if [[ -f "${DIR}/admin-settings.json" ]]; then
  _log "Merging admin-settings.json (adminUsers) into extras"
  EXTRAS_WITH_ADMIN=$(jq -s '.[0] * {
    "adminUsers": (.[1].adminUsers // []),
  }' "$EXTRAS_FILE" "${DIR}/admin-settings.json")
  echo "$EXTRAS_WITH_ADMIN" > "$EXTRAS_FILE"
fi

_log "Wrote $(wc -c < "$EXTRAS_FILE" | tr -d ' ') bytes"

echo
_info "Assembly complete"
echo
echo "  ${PARAMS_FILE}  ← for deploy.sh (Bicep)"
echo "  ${EXTRAS_FILE}  ← for apply-extras.sh (data-plane)"
echo
echo "Deploy with:"
echo "  ./deploy.sh ${PARAMS_FILE}"
echo "  ./apply-extras.sh ${AGENT_SUB:-\$(az account show -q id -o tsv)} ${AGENT_RG} ${AGENT_NAME} ${EXTRAS_FILE}"
echo
