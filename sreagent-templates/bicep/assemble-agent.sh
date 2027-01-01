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
# File references in config/ JSONs (paths to .md files) are resolved inline and
# must stay inside the export directory.
#
# The secrets file is read as plain KEY=value data. Values load literally: one
# matching pair of surrounding quotes is removed, and nothing is expanded.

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

# Keys in the secrets file must not redirect where this script reads or writes.
readonly DIR SECRETS OUT_PREFIX PARAMS_FILE EXTRAS_FILE

# ── Load secrets into env vars (for connector token substitution) ──
# Names that change how the shell, interpreters or loaders behave are not settings.
is_reserved_env_name() {
  case "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')" in
    PATH|BASH_ENV|ENV|SHELLOPTS|BASHOPTS|IFS|PS4|PROMPT_COMMAND|CDPATH|GLOBIGNORE) return 0 ;;
    PERL5LIB|PERL5OPT|RUBYOPT|RUBYLIB|NODE_OPTIONS|NODE_PATH|JQ_LIBRARY_PATH) return 0 ;;
    PSMODULEPATH|HOME|TMPDIR|TEMP|TMP|COMSPEC|PATHEXT|SYSTEMROOT) return 0 ;;
    LD_*|DYLD_*|PYTHON*|BASH_FUNC_*) return 0 ;;
  esac
  return 1
}

# Locals are prefixed so that exporting a key such as "value" reaches the environment.
load_secrets() {
  local __line __key __value __number=0
  while IFS= read -r __line || [[ -n "$__line" ]]; do
    __number=$((__number + 1))
    __line="${__line%$'\r'}"
    __line="${__line#"${__line%%[![:space:]]*}"}"
    [[ -z "$__line" || "$__line" == '#'* ]] && continue
    if [[ "$__line" =~ ^export[[:space:]]+(.*)$ ]]; then
      __line="${BASH_REMATCH[1]}"
    fi
    __key="${__line%%=*}"
    if [[ "$__line" != *=* || ! "$__key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
      _log "WARN: skipped line ${__number} of the secrets file (expected KEY=value)" >&2
      continue
    fi
    if is_reserved_env_name "$__key"; then
      _log "WARN: skipped reserved name ${__key} in the secrets file" >&2
      continue
    fi
    __value="${__line#*=}"
    if [[ ${#__value} -ge 2 && ( "$__value" == \"*\" || "$__value" == \'*\' ) ]]; then
      __value="${__value:1:${#__value}-2}"
    fi
    # Assigning a read-only name ends the script, so try it in a subshell first.
    if ! (export "${__key}=${__value}") 2>/dev/null; then
      _log "WARN: skipped reserved name ${__key} in the secrets file" >&2
      continue
    fi
    export "${__key}=${__value}"
  done < "$1"
}

if [[ -f "$SECRETS" ]]; then
  _info "Loading secrets from ${SECRETS}"
  load_secrets "$SECRETS"
fi

# ── Helper: resolve file references in JSON ──
# Config JSONs use relative paths like "skills/my-skill.md" for content fields.
# This function reads the file and inlines its content. A reference that leaves
# the recipe directory stops assembly; a missing file leaves the string unchanged.
resolve_file_refs() {
  local json="$1" base_dir="$2"
  python3 -c '
import json, sys, os
base = os.path.realpath(sys.argv[1])
data = json.load(sys.stdin.buffer)
def read_inside(rel):
    if os.path.isabs(rel):
        raise SystemExit("file reference must be relative to the recipe: " + rel)
    path = os.path.realpath(os.path.join(base, rel))
    try:
        inside = os.path.commonpath([base, path]) == base
    except ValueError:
        inside = False
    if not inside:
        raise SystemExit("file reference resolves outside the recipe directory: " + rel)
    if os.path.isfile(path):
        with open(path, encoding="utf-8") as f:
            return f.read()
    return None
def resolve(obj):
    if isinstance(obj, str):
        # Check for a relative path to a file in config/
        for prefix in ["skills/", "subagents/", "common-prompts/"]:
            if obj.startswith(prefix) and obj.endswith((".md", ".txt")):
                text = read_inside(os.path.join("config", obj))
                if text is not None:
                    return text
        # Also handle _file: prefix (legacy)
        if obj.startswith("_file:"):
            text = read_inside(obj[6:])
            if text is not None:
                return text
        return obj
    elif isinstance(obj, dict):
        return {k: resolve(v) for k, v in obj.items()}
    elif isinstance(obj, list):
        return [resolve(v) for v in obj]
    return obj
print(json.dumps(resolve(data)))
' "$base_dir" <<< "$json"
}

# ── Helper: collect all YAML (or JSON) files from a config subdirectory into a JSON array ──
# Reads from config/ and automations/
collect_config() {
  local subdir="$1"
  local result="[]"
  for base in "${DIR}/config" "${DIR}/automations"; do
    local full="${base}/${subdir}"
    if [[ -d "$full" ]]; then
      local items="[]"
      # Read YAML files
      for f in "${full}"/*.yaml "${full}"/*.yml; do
        [[ -f "$f" ]] || continue
        local item
        item=$(python3 -c '
import sys, yaml, json
with open(sys.argv[1]) as fh:
    data = yaml.safe_load(fh)
print(json.dumps(data))
' "$f" 2>/dev/null) || continue
        items=$(echo "$items" | jq -c --argjson i "$item" '. + [$i]')
      done
      # Also read JSON files (for backward compat)
      for f in "${full}"/*.json; do
        [[ -f "$f" ]] || continue
        local item
        item=$(cat "$f") || continue
        items=$(echo "$items" | jq -c --argjson i "$item" '. + [$i]' 2>/dev/null) || continue
      done
      result=$(echo "$result" "$items" | jq -sc 'add // []')
    fi
  done
  echo "$result" | jq -c '[.[] | select((if has("enabled") then .enabled else true end) == true) | del(.enabled)]'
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
AGENT365_ENABLED=$(echo "$AGENT_JSON" | jq -r '.agent365.enabled // false')
# An unrendered recipe placeholder means the optional setting was never enabled.
[[ "$AGENT365_ENABLED" =~ ^\{\{[^}]*:bool\}\}$ ]] && AGENT365_ENABLED=false
AGENT_IDENTITY_NAME=$(echo "$AGENT_JSON" | jq -r '.agent365.identityName // ""')
AGENT_IDENTITY_SPONSOR=$(echo "$AGENT_JSON" | jq -r '.agent365.sponsorObjectId // ""')
AGENT_IDENTITY_TENANT=$(echo "$AGENT_JSON" | jq -r '.agent365.tenantId // ""')
AGENT_USER_NAME=$(echo "$AGENT_JSON" | jq -r '.agent365.agentUser.userName // ""')
AGENT_USER_DOMAIN=$(echo "$AGENT_JSON" | jq -r '.agent365.agentUser.domain // ""')
AGENT_USER_DISPLAY_NAME=$(echo "$AGENT_JSON" | jq -r '.agent365.agentUser.displayName // ""')

if [[ "$AGENT365_ENABLED" != "true" && "$AGENT365_ENABLED" != "false" ]]; then
  echo "Error: agent365.enabled must be true or false" >&2
  exit 1
fi
if [[ "$AGENT365_ENABLED" == "true" ]]; then
  missing=()
  [[ -n "$AGENT_IDENTITY_SPONSOR" ]] || missing+=("agent365.sponsorObjectId")
  [[ -n "$AGENT_USER_DOMAIN" ]] || missing+=("agent365.agentUser.domain")
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Error: Agent 365 identity provisioning requires: ${missing[*]}" >&2
    exit 1
  fi
fi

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

# A2A connections — single file with incoming/outgoing arrays
A2A='{"incoming":[],"outgoing":[]}'
if [[ -f "${DIR}/a2a.json" ]]; then
  A2A=$(resolve_env_vars "$(cat "${DIR}/a2a.json")")
  if ! echo "$A2A" | jq -e '
    type == "object"
    and ((.incoming // []) | type == "array")
    and ((.outgoing // []) | type == "array")
  ' >/dev/null; then
    echo "Error: ${DIR}/a2a.json must contain incoming and outgoing arrays" >&2
    exit 1
  fi
  _log "a2a: $(echo "$A2A" | jq '((.incoming // []) | length) + ((.outgoing // []) | length)') connection(s)"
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
  --argjson enableAgent365 "$AGENT365_ENABLED" \
  --arg agentIdentityName "$AGENT_IDENTITY_NAME" \
  --arg agentIdentitySponsor "$AGENT_IDENTITY_SPONSOR" \
  --arg agentIdentityTenant "$AGENT_IDENTITY_TENANT" \
  --arg agentUserName "$AGENT_USER_NAME" \
  --arg agentUserDomain "$AGENT_USER_DOMAIN" \
  --arg agentUserDisplayName "$AGENT_USER_DISPLAY_NAME" \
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
  --argjson connectors "$CONNECTORS" \
  --argjson tools "$TOOLS" \
  --argjson skills "$SKILLS" \
  --argjson subagents "$SUBAGENTS" \
  --argjson scheduledTasks "$SCHEDULED_TASKS" \
  --argjson incidentFilters "$INCIDENT_FILTERS" \
  --argjson commonPrompts "$COMMON_PROMPTS" \
  --argjson pluginConfigs "$PLUGIN_CONFIGS" \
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
      "enableAgent365Identity":        { "value": $enableAgent365 },
      "agentIdentityName":             { "value": $agentIdentityName },
      "agentIdentitySponsorObjectId":  { "value": $agentIdentitySponsor },
      "agentIdentityTenantId":         { "value": $agentIdentityTenant },
      "agentUserName":                 { "value": $agentUserName },
      "agentUserDomain":               { "value": $agentUserDomain },
      "agentUserDisplayName":          { "value": $agentUserDisplayName },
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
      "enableA2A":                     { "value": ($toggles.enableA2A // false) },
      "enableWebhookBridge":           { "value": ($toggles.enableWebhookBridge // false) },
      "webhookBridgeTriggerUrl":       { "value": ($toggles.webhookBridgeTriggerUrl // "") },
      "connectors":                    { "value": [$connectors[] | select(.properties.dataConnectorType != "KnowledgeFile")] },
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

jq -n \
  --argjson repos "$REPOS" \
  --argjson incidentPlatforms "$INCIDENT_PLATFORMS" \
  --argjson incidentFilters "$INCIDENT_FILTERS" \
  --argjson scheduledTasks "$SCHEDULED_TASKS" \
  --argjson hooks "$HOOKS" \
  --argjson commonPrompts "$COMMON_PROMPTS" \
  --argjson httpTriggers "$HTTP_TRIGGERS" \
  --argjson knowledge "$KNOWLEDGE" \
  --argjson knowledgeItems "$KNOWLEDGE_ITEMS" \
  --argjson synthesizedKnowledge "$SYNTH_KNOWLEDGE" \
  --arg synthesizedKnowledgeDir "$SYNTH_KNOWLEDGE_DIR" \
  --argjson repoInstructions "$REPO_INSTRUCTIONS" \
  --argjson marketplaces "$MARKETPLACES" \
  --argjson installations "$INSTALLATIONS" \
  --argjson connectors "$CONNECTORS" \
  --argjson skills "$SKILLS" \
  --argjson subagents "$SUBAGENTS" \
  --argjson tools "$TOOLS" \
  --argjson pluginConfigs "$PLUGIN_CONFIGS" \
  --argjson toolPermissions "$TOOL_PERMISSIONS" \
  --argjson a2a "$A2A" \
  --argjson githubDomains "$GITHUB_DOMAINS" \
  --argjson connectorV2 "$CONNECTORV2" \
  --arg recipeDir "$(cd "$DIR" && pwd -P)" \
  '{
    "repos": $repos,
    "incidentPlatforms": $incidentPlatforms,
    "incidentFilters": $incidentFilters,
    "scheduledTasks": $scheduledTasks,
    "hooks": [($hooks // [])[] | {name: (.metadata.name // .name), type: (.type // "GlobalHook"), tags: (.tags // []), properties: (.spec // .properties // {})}],
    "commonPrompts": [($commonPrompts // [])[] | {name: (.metadata.name // .name), type: (.type // "CommonPrompt"), tags: (.tags // []), properties: (.spec // .properties // {})}],
    "httpTriggers": $httpTriggers,
    "knowledge": $knowledge,
    "knowledgeItems": $knowledgeItems,
    "synthesizedKnowledge": $synthesizedKnowledge,
    "synthesizedKnowledgeDir": $synthesizedKnowledgeDir,
    "repoInstructions": $repoInstructions,
    "plugins": {
      "marketplaces": $marketplaces,
      "installations": $installations
    },
    "connectors": [$connectors[] | select(.properties.dataConnectorType == "Mcp")],
    "skills": $skills,
    "subagents": $subagents,
    "tools": $tools,
    "pluginConfigs": [($pluginConfigs // [])[] | {name: (.metadata.name // .name), type: (.type // "Plugin"), tags: (.tags // []), properties: (.spec // .properties // {})}],
    "toolPermissions": $toolPermissions,
    "a2a": $a2a,
    "githubDomains": $githubDomains,
    "connectorV2": $connectorV2
  }
  # apply-extras resolves knowledge[].localPath against the recipe directory.
  + (if any($knowledge[]?; (.localPath? // "") != "") then {"recipeDir": $recipeDir} else {} end)
  ' > "$EXTRAS_FILE"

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
