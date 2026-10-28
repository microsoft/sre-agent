# Exportando a Configuração do Azure SRE Agent

Este runbook exporta um Azure SRE Agent para um diretório de configuração implantável, para backup, revisão ou clonagem. Ele usa `bin\ps\Export-Agent.ps1`, que lê os recursos ARM do agente e a configuração suportada do plano de dados, gerando arquivos compatíveis com `Deploy-Agent.ps1` e `Verify-Agent.ps1`.

> [!IMPORTANT]
> Trate a exportação como dado sensível do cliente. Ela pode conter runbooks, conteúdo de prompts, instruções de repositórios, insights de sessões, metadados de endpoints e configurações de conectores. O script grava segredos recuperáveis de conectores em `connectors.secrets.env`; esse arquivo é ignorado pelo `.gitignore` gerado e nunca deve ser commitado, enviado por e-mail ou armazenado em um arquivo não criptografado.

## 1. Preparar a estação de trabalho

Execute o procedimento a partir de uma estação administrativa controlada ou do Azure Cloud Shell com acesso ao tenant do cliente. A conta precisa ter permissão para ler o recurso ARM do SRE Agent e seus recursos filhos, obter um token para `https://azuresre.dev` e ler a configuração do plano de dados do agente.

Instale ou valide os requisitos a seguir:

| Requisito | Verificação | Observações |
|---|---|---|
| PowerShell 7+ | `pwsh --version` | Obrigatório para o exportador PowerShell. |
| Azure CLI | `az version` | Autentique-se no tenant do cliente antes da exportação. |
| jq | `jq --version` | O exportador o utiliza para transformar JSON. No Windows: `winget install -e --id jqlang.jq`. |
| Python 3 e PyYAML | `python --version`; `python -c "import yaml"` | Se necessário: `python -m pip install pyyaml`. |
| curl | `curl --version` | Usado para recuperar a configuração suportada do plano de dados. |

Clone este repositório na estação controlada e acesse a pasta de templates:

```powershell
Set-Location C:\work\sre-agent\sreagent-templates
```

Autentique-se e selecione explicitamente a assinatura do cliente. Não dependa de uma assinatura selecionada anteriormente.

```powershell
az login --tenant <customer-tenant-id>
az account set --subscription <customer-subscription-id>
az account show --query "{subscription:id,name:name,tenant:tenantId}" -o jsonc
```

## 2. Identificar o agente de origem

Registre com o cliente a assinatura, o resource group e o nome do agente. Confirme que o recurso está íntegro antes de exportá-lo:

```powershell
$Subscription = '<customer-subscription-id>'
$ResourceGroup = '<source-resource-group>'
$AgentName = '<source-agent-name>'

az resource show `
  --resource-group $ResourceGroup `
  --name $AgentName `
  --resource-type Microsoft.App/agents `
  --api-version 2025-05-01-preview `
  -o jsonc
```

Se esse comando falhar, resolva problemas de acesso, assinatura ou nome do recurso antes de continuar. O exportador é interrompido se não puder ler o agente ou resolver seu endpoint.

## 3. Visualizar a exportação

Primeiro, execute um dry run. Ele autentica no agente de origem e exibe o inventário sem gravar arquivos:

```powershell
.\bin\ps\Export-Agent.ps1 `
  -Subscription $Subscription `
  -ResourceGroup $ResourceGroup `
  -AgentName $AgentName `
  -IncludeAll `
  -DryRun
```

Revise o resumo com o cliente. Ele lista conectores, skills, subagentes, hooks, prompts comuns, gatilhos HTTP, repositórios, tarefas agendadas, filtros de incidentes, plataformas de incidentes, configuração de plugins, knowledge e insights de sessões encontrados pelo script. Investigue erros de autenticação ou contagens inesperadamente zeradas antes de realizar o backup.

## 4. Exportar a configuração completa

Crie a exportação em um local criptografado e aprovado pelo cliente. `-IncludeAll` também inclui instruções de repositórios; omita-o somente se essas instruções estiverem deliberadamente fora de escopo.

```powershell
$Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$ExportPath = "C:\CustomerBackups\SRE-Agent\$AgentName-$Timestamp"

.\bin\ps\Export-Agent.ps1 `
  -Subscription $Subscription `
  -ResourceGroup $ResourceGroup `
  -AgentName $AgentName `
  -Output $ExportPath `
  -IncludeAll
```

Não use `-NoDownload` para um backup recuperável: ele registra metadados, mas não baixa conteúdo disponível. A exportação pode emitir avisos quando uma fonte de knowledge não possui API de download ou não pode ser baixada; preserve a saída do console e obtenha os arquivos-fonte faltantes pelo processo aprovado pelo cliente.

O diretório resultante tem esta estrutura de alto nível:

```text
<export>\
  agent.json                    Identidade, acesso, modelo e toggles do agente
  connectors.json               Configuração de conectores com referências a segredos
  connectors.secrets.env        Segredos de conectores; nunca commitar ou compartilhar
  expected-config.json          Inventário esperado para validação pós-implantação
  admin-settings.json           Presente somente para administradores entre tenants
  config\                       Skills, subagentes, ferramentas, hooks, prompts, repos, plugins
  automations\                  Tarefas, filtros de roteamento, gatilhos, plataformas
  data\                         Knowledge, memória do workspace, instruções de repos e insights
  .gitignore                    Exclui segredos e dados baixados por padrão
```

## 5. Proteger e validar o backup

Confirme que os arquivos esperados existem e que as regras de ignore geradas protegem segredos e dados baixados:

```powershell
Test-Path "$ExportPath\agent.json"
Test-Path "$ExportPath\connectors.json"
Test-Path "$ExportPath\expected-config.json"
Test-Path "$ExportPath\connectors.secrets.env"

Get-Content "$ExportPath\agent.json" -Raw | ConvertFrom-Json | Out-Null
Get-Content "$ExportPath\connectors.json" -Raw | ConvertFrom-Json | Out-Null
Get-Content "$ExportPath\expected-config.json" -Raw | ConvertFrom-Json | Out-Null
```

Antes de colocar a exportação no Git, mantenha somente os arquivos de configuração aprovados. O `.gitignore` gerado exclui `connectors.secrets.env`, todos os arquivos `*.secrets.env` e `data\`; valide que ele não foi substituído:

```powershell
Set-Location $ExportPath
git init
git check-ignore -v connectors.secrets.env data\knowledge
```

Armazene `connectors.secrets.env` no gerenciador de segredos aprovado pelo cliente. Se o diretório precisar ser arquivado, use um arquivo criptografado e siga as políticas do cliente para retenção e controle de acesso. Nunca considere `.gitignore` uma barreira de segurança.

## 6. Restaurar ou clonar a configuração

Para backup, preserve os arquivos exportados sem alteração. Para uma clonagem, crie uma cópia de trabalho fora do backup protegido e atualize-a para o destino:

1. Altere `identity.agentName`, `identity.resourceGroup`, `identity.location` e, quando aplicável, `identity.subscription` no `agent.json`.
2. Substitua os IDs de recurso de origem em `connectors.json` por recursos de destino do Application Insights, Log Analytics, ADX ou outros conectores.
3. Preencha `connectors.secrets.env` a partir do gerenciador de segredos do cliente. Chaves de conexão do PagerDuty e do ServiceNow normalmente são ocultadas pela API e devem ser fornecidas novamente.
4. Revise `automations\`, `config\repos\`, gatilhos HTTP, skills, prompts e configurações de acesso para identificar nomes do ambiente de origem ou dados do cliente.
5. Garanta que a managed identity de destino possua as funções RBAC de menor privilégio necessárias para cada conector e resource group de destino.

O exemplo a seguir cria uma exportação orientada a clonagem diretamente. Ele altera apenas os campos de identidade fornecidos; não redireciona recursos de conectores nem recria segredos.

```powershell
.\bin\ps\Export-Agent.ps1 `
  -Subscription $Subscription `
  -ResourceGroup $ResourceGroup `
  -AgentName $AgentName `
  -Output C:\work\customer-agent-clone `
  -IncludeAll `
  -Set @{
    agentName = '<destination-agent-name>'
    resourceGroup = '<destination-resource-group>'
    location = '<destination-azure-region>'
  }
```

Valide a cópia de trabalho usando ARM what-if e, depois, implante-a:

```powershell
.\bin\ps\Deploy-Agent.ps1 -InputPath C:\work\customer-agent-clone -WhatIf_
.\bin\ps\Deploy-Agent.ps1 -InputPath C:\work\customer-agent-clone
```

A implantação aplica a configuração ARM e, em seguida, a configuração suportada do plano de dados. Ela não transfere sessões OAuth; entre novamente no portal do SRE Agent para GitHub, Azure DevOps ou outras integrações baseadas em OAuth.

## 7. Verificar o agente restaurado

Após a conclusão da implantação, valide o destino com o inventário exportado:

```powershell
.\bin\ps\Verify-Agent.ps1 `
  -Subscription '<destination-subscription-id>' `
  -ResourceGroup '<destination-resource-group>' `
  -AgentName '<destination-agent-name>' `
  -Expected C:\work\customer-agent-clone
```

O verificador compara configurações do agente e contagens/nomes exportados de conectores, skills, subagentes, hooks, prompts comuns, tarefas agendadas, planos de resposta e repositórios. Ele encerra com código diferente de zero quando alguma comparação falha.

Depois da validação automatizada, conclua uma verificação funcional no portal:

1. Confirme que cada conector está íntegro e autorize novamente os repositórios baseados em OAuth.
2. Teste uma investigação somente leitura em um recurso de destino não produtivo.
3. Invoque cada gatilho HTTP aprovado a partir de sua origem autorizada.
4. Confirme com o cliente o agendamento das tarefas e o roteamento dos filtros de incidentes.
5. Registre no change record do cliente o timestamp da exportação, a identidade de origem, os avisos, o resultado da validação e a localização do backup.

## Escopo e limitações de recuperação

O exportador captura as superfícies de configuração suportadas pelas APIs ARM e do plano de dados atuais. Ele sanitiza padrões conhecidos de segredos na configuração implantável e separa tokens de conectores extraídos em `connectors.secrets.env`, mas não consegue exportar credenciais que as APIs ocultam propositalmente. Sessões OAuth, logins de portal e estado de sistemas externos devem ser restabelecidos separadamente.

O conteúdo de knowledge e memória do workspace é baixado somente quando o plano de dados o expõe. Portanto, uma exportação bem-sucedida é um backup de configuração, e não uma comprovação de prontidão de disaster recovery ponta a ponta. Sempre preserve os documentos-fonte de knowledge e valide uma restauração em ambiente não produtivo aprovado antes de depender do backup para recuperação.
