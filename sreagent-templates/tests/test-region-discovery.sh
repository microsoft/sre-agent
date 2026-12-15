#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAKE_BIN="$TMP/bin"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/az" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_AZ_CALLS:?}"
case "$1 $2" in
  "account show")
    printf '%s\n' "default-subscription"
    ;;
  "provider show")
    [[ -z "${FAKE_PROVIDER_FAIL:-}" ]] || exit 1
    printf '%s\n' '["East US 2","Poland Central","North Central US (Stage)"]'
    ;;
  "rest --method")
    if [[ "$*" != *"/locations?"* ]]; then
      printf '%s\n' '{"value":[]}'
      exit 0
    fi
    printf '%s\n' '[{"name":"eastus2","displayName":"East US 2"},{"name":"polandcentral","displayName":"Poland Central"}]'
    ;;
  "group exists")
    printf '%s\n' "${FAKE_RG_EXISTS:?}"
    ;;
  "deployment sub")
    printf '%s\n' '{"properties":{"provisioningState":"Succeeded"}}'
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$FAKE_BIN/az"

export PATH="$FAKE_BIN:$PATH"
export FAKE_AZ_CALLS="$TMP/az-calls"
source "$ROOT/bin/region-utils.sh"

[[ "$(resolve_azure_subscription "")" == "default-subscription" ]]
[[ "$(resolve_azure_subscription "explicit-subscription")" == "explicit-subscription" ]]

regions=$(get_sre_agent_regions "target-subscription")
[[ "$regions" == $'eastus2\npolandcentral' ]]
grep -Fq "provider show --subscription target-subscription" "$FAKE_AZ_CALLS"
grep -Fq "subscriptions/target-subscription/locations" "$FAKE_AZ_CALLS"

validate_sre_agent_region "target-subscription" "polandcentral"
if output=$(validate_sre_agent_region "target-subscription" "westus3" 2>&1); then
  echo "FAIL: unavailable region passed validation" >&2
  exit 1
fi
[[ "$output" == *"westus3"* ]]
[[ "$output" == *"learn.microsoft.com/azure/sre-agent/supported-regions"* ]]

fallback_regions=$(FAKE_PROVIDER_FAIL=1 get_sre_agent_regions_or_fallback "target-subscription" 2>/dev/null)
[[ "$(wc -l <<<"$fallback_regions" | tr -d ' ')" == "20" ]]
grep -Fxq "southcentralus" <<<"$fallback_regions"

output_dir="$TMP/generated-agent"
"$ROOT/bin/new-agent.sh" \
  --recipe minimal \
  --subscription target-subscription \
  --set agentName=region-test \
  --set resourceGroup=region-test-rg \
  --set location=polandcentral \
  --set targetRGs=target-rg \
  --non-interactive \
  --no-telemetry \
  --output "$output_dir" >/dev/null
[[ "$(jq -r '.identity.subscription' "$output_dir/agent.json")" == "target-subscription" ]]
[[ "$(jq -r '.identity.location' "$output_dir/agent.json")" == "polandcentral" ]]

params="$TMP/clone.parameters.json"
cat > "$params" <<'EOF'
{
  "parameters": {
    "agentName": {"value":"region-test"},
    "agentResourceGroupName": {"value":"eastus2-rg"},
    "location": {"value":"polandcentral"},
    "targetResourceGroups": {"value":[]}
  }
}
EOF

for exists in true false; do
  create_rg=true
  [[ "$exists" != true ]] || create_rg=false
  for operation in what-if create; do
    : > "$FAKE_AZ_CALLS"
    args=()
    [[ "$operation" != what-if ]] || args+=(--what-if)
    TMPDIR="$TMP" FAKE_RG_EXISTS="$exists" bash "$ROOT/bin/deploy.sh" \
      "$params" --subscription target-subscription --no-telemetry ${args[@]+"${args[@]}"} >/dev/null
    grep -Fq "group exists --subscription target-subscription -n eastus2-rg" "$FAKE_AZ_CALLS"
    call=$(grep "^deployment sub $operation " "$FAKE_AZ_CALLS")
    [[ "$call" == *" --location polandcentral "* && "$call" == *" createAgentResourceGroup=$create_rg "* ]]
  done
done

echo "PASS: region discovery uses the selected subscription"
echo "PASS: Bicep deployment and what-if preserve the requested agent region in existing and new groups"