---
name: pr-deployment-guard
description: Receives PR webhooks from GitHub and triggers the deployment guard to analyze changes for production safety.
agent: deployment-guard
agentMode: autonomous
---

A PR webhook has been received from the connected GitHub repo. Follow the deployment-guard-analysis skill.
