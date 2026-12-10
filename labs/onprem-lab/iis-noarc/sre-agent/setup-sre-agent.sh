#!/usr/bin/env bash
set -euo pipefail

AGENT_NAME=""
RESOURCE_GROUP=""
LOCATION=""
TARGET_RESOURCE_GROUP=""
BACKEND="bicep"
WORK_DIR="${PWD}/.sre-agent-work"

usage() {
  cat <<USAGE
Usage: $0 --agent-name NAME --resource-group RG --location REGION \\
          --target-resource-group TARGET_RG [options]

Options:
  --backend bicep|terraform    Deployment backend. Default: bicep
  --work-dir PATH              Clone/config directory
  -h, --help                   Show this help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --agent-name) AGENT_NAME="$2"; shift 2 ;;
    --resource-group) RESOURCE_GROUP="$2"; shift 2 ;;
    --location) LOCATION="$2"; shift 2 ;;
    --target-resource-group) TARGET_RESOURCE_GROUP="$2"; shift 2 ;;
    --backend) BACKEND="$2"; shift 2 ;;
    --work-dir) WORK_DIR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

for value in AGENT_NAME RESOURCE_GROUP LOCATION TARGET_RESOURCE_GROUP; do
  [[ -n "${!value}" ]] || { echo "Missing required argument for ${value}." >&2; usage; exit 1; }
done

[[ "$BACKEND" == "bicep" || "$BACKEND" == "terraform" ]] || {
  echo "--backend must be bicep or terraform." >&2; exit 1;
}

for command in git az jq; do
  command -v "$command" >/dev/null 2>&1 || { echo "Required command not found: $command" >&2; exit 1; }
done

REPO_DIR="$WORK_DIR/repository"
TEMPLATES_DIR="$REPO_DIR/sreagent-templates"
CONFIG_DIR="$WORK_DIR/$AGENT_NAME"

mkdir -p "$WORK_DIR"
if [[ -d "$REPO_DIR/.git" ]]; then
  git -C "$REPO_DIR" pull --ff-only
else
  git clone https://github.com/microsoft/sre-agent.git "$REPO_DIR"
fi

cd "$TEMPLATES_DIR"

# These commands are from the current official Azure SRE Agent IaC documentation.
bash bin/check-prerequisites.sh
rm -rf "$CONFIG_DIR"
./bin/new-agent.sh \
  --non-interactive \
  --set "agentName=$AGENT_NAME" \
  --set "resourceGroup=$RESOURCE_GROUP" \
  --set "location=$LOCATION" \
  --set "targetRGs=$TARGET_RESOURCE_GROUP" \
  -o "$CONFIG_DIR"

if [[ "$BACKEND" == "terraform" ]]; then
  command -v terraform >/dev/null 2>&1 || { echo "Terraform 1.5+ is required." >&2; exit 1; }
  ./bin/deploy-tf.sh "$CONFIG_DIR"
else
  ./bin/deploy.sh "$CONFIG_DIR"
fi

cat <<SUMMARY

SRE Agent deployment completed.
Generated configuration: $CONFIG_DIR

Next, add the lab MCP connector in the SRE Agent portal:
  Build + setup > Extensions > Connectors > Add connector > MCP Server

Use the IIS VM's privately reachable endpoint, for example:
  http://192.168.200.10:3001

Then select:
  get_iis_sites
  get_iis_http_logs
  get_system_metrics
SUMMARY
