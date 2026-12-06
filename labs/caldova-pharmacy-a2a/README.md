# Caldova Pharmacy A2A

Caldova Pharmacy is a prescription-fulfillment application organized around a shared platform team and two application teams. It demonstrates one-level Azure SRE Agent delegation without embedding failure hints, investigation playbooks, or fault controls in the service.

## Architecture

```mermaid
flowchart LR
    User[Pharmacy user] --> Portal[Portal + Gateway]
    Portal --> Orders[Prescription Orders API]
    Orders --> Risk[Medication Risk API]
    Orders --> OrdersDb[(Orders PostgreSQL)]
    Risk --> RiskDb[(Risk PostgreSQL)]

    Operator[SRE operator] --> PlatformAgent[caldova-platform-sre]
    ServiceNow[ServiceNow P1/P2 incidents] --> PlatformAgent
    PlatformAgent -->|one handoff| OrdersAgent[caldova-orders-sre]
    PlatformAgent -->|one handoff| RiskAgent[caldova-medication-risk-sre]
    OrdersAgent --> PlatformAgent
    RiskAgent --> PlatformAgent
```

The application runs on Azure Container Apps. Orders and Medication Risk have internal ingress and separate PostgreSQL databases; the gateway is the only public service. Shared telemetry is stored in Log Analytics and Application Insights.

## Source

- [`app/`](app/) - TypeScript services and React portal
- [`infra/`](infra/) - subscription-scope Bicep
- [`../../sreagent-templates/recipes/caldova-platform-azmon-lawappinsights-a2a/`](../../sreagent-templates/recipes/caldova-platform-azmon-lawappinsights-a2a/) - platform agent recipe
- [`../../sreagent-templates/recipes/caldova-orders-azmon-lawappinsights-a2a/`](../../sreagent-templates/recipes/caldova-orders-azmon-lawappinsights-a2a/) - Orders agent recipe
- [`../../sreagent-templates/recipes/caldova-medication-risk-azmon-lawappinsights-a2a/`](../../sreagent-templates/recipes/caldova-medication-risk-azmon-lawappinsights-a2a/) - Medication Risk agent recipe

## Team boundaries

| Team | Application ownership | Agent |
|---|---|---|
| Platform | Gateway, Container Apps environment, networking, registry, shared telemetry | `caldova-platform-sre` |
| Prescription Orders | Orders API, fulfillment workflow, Orders PostgreSQL | `caldova-orders-sre` |
| Medication Risk | Safety API, medication-risk decisions, Risk PostgreSQL | `caldova-medication-risk-sre` |

The platform agent can call either application-team agent. Application-team agents do not call each other and return their findings to the platform agent for final synthesis.

Each agent has a deterministic pre-tool write guard and global tool access policy. Azure write commands require approval and must explicitly target only the team's resource group: Platform writes to `caldova-pharmacy-showcase-platform-rg`, Orders writes to `caldova-pharmacy-showcase-orders-rg`, and Medication Risk writes to `caldova-pharmacy-showcase-risk-rg`. This restriction applies even when the end user's Azure identity has broader permissions.

## Deployment

Infrastructure uses a two-phase deployment:

1. Deploy resource groups, networking, registry, databases, identities, and monitoring with `deployApplications=false`.
2. Build the three images in ACR and redeploy with immutable image tags and `deployApplications=true`.

See [`infra/README.md`](infra/README.md) for parameters and commands. The service images use [`app/`](app/) as their Docker build context.

After all three agents are deployed, apply each generated recipe's extras. The Orders and Medication Risk recipes allow only the platform agent's managed identities and grant them the target-scoped A2A caller permissions; the platform recipe creates its two outgoing UAMI connections and verifies authenticated agent-card discovery.

### Optional ServiceNow incident intake

ServiceNow is off by default in the Platform agent recipe. Set `enableServiceNow=true`; the recipe then prompts for the ServiceNow instance, API username, and hidden password. Applying the generated recipe extras configures the ServiceNow incident platform and installs the `caldova-servicenow-p1p2` response plan for priorities 1 and 2 in Review mode, routed to `servicenow-incident-responder`. When disabled, the generated extras contain no ServiceNow incident platform, response plan, or responder.

The Platform agent recipe includes a custom ServiceNow incident responder with the lifecycle prompt and tools to acknowledge, add work notes, coordinate with the application-team agents, mitigate after approval, verify recovery, and resolve the incident.

An agent supports one incident platform at a time, so this replaces any existing incident-platform configuration on `caldova-platform-sre`. Use a dedicated least-privilege ServiceNow API account for a persistent environment rather than an administrator account.

## Validation

From [`app/`](app/):

```bash
npm ci
npm run lint
npm run typecheck
LOG_LEVEL=silent npm test -- --reporter=default
npm run build
```

The gateway, Orders API, and Medication Risk API expose `/health/live`, `/health/ready`, and `/health/dependencies`.
