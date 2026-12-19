<a id="4286c679-0001"></a>

<a id="exemplo-text-to-sql-do-yuruna"></a>

# Yuruna Text-to-SQL

> **Versão inicial.** Execute a aplicação localmente com PostgreSQL ou implante-a em 3 fases.
> Consulte [Integração com o Yuruna](#integração-com-o-yuruna) para ver `Deploy-Resource`, `Publish-Component` e `Deploy-Workload`.

A aplicação web de text-to-SQL permite apenas consultas e usa ASP.NET Core
(.NET 10) Razor Pages e PostgreSQL. A linha do tempo do agente mostra as
etapas desde a recuperação do esquema até a execução da consulta, passando pela geração
de SQL, validação estática e verificação de cardinalidade com EXPLAIN.

O cliente padrão baseado em regras funciona offline com PostgreSQL local.
`USE_LOCAL_MODEL` seleciona primeiro o Ollama. Caso contrário, definir
`ANTHROPIC_API_KEY` ativa o cliente Claude (`Services/ClaudeLlmClient.cs`).

| Caminho | O que é |
| ---- | ---------- |
| [db/schema.sql](../../../../example/text-to-sql/db/schema.sql) | Esquema do PostgreSQL + dados iniciais (assinaturas / churn / faturas) |
| [components/frontend/text-to-sql-ui/](../../../../example/text-to-sql/components/frontend/text-to-sql-ui/) | Aplicação ASP.NET Core (.NET 10) Razor Pages para consultas text-to-SQL |

<a id="4286c679-0002"></a>

## Início rápido

<a id="4286c679-0003"></a>

<a id="1--preparar-o-postgresql"></a>

### 1 - Preparar o PostgreSQL

Qualquer PostgreSQL local >= 14 funciona (imagem Docker, um script de
configuração `<guest>.postgresql.sh` de convidado Yuruna ou uma instalação
nativa). Use um banco de dados descartável, pois o script exclui e recria
as tabelas do exemplo. Execute estes comandos como superusuário no diretório
do exemplo.

```powershell
psql -h localhost -U postgres -c "CREATE DATABASE yuruna_demo;"
psql -v ON_ERROR_STOP=1 -h localhost -U postgres -d yuruna_demo -f db/schema.sql
```

Os dados das assinaturas permitem testar a recuperação do esquema em tabelas
de tamanhos diferentes ligadas por chaves estrangeiras. A busca considera os
nomes das tabelas e das colunas e as descrições gravadas com `COMMENT ON TABLE`.
Para contar as assinaturas por categoria de plano, faça a junção de
`subscription` com `plan_tier` pela coluna `tier_id` e agrupe por
`plan_tier.tier_code`. O comentário da coluna registra o nome anterior, `plan_code`.

O `schema.sql` cria o papel `yuruna_agent_ro` com permissões de `SELECT` apenas
sobre colunas explicitamente consideradas seguras. Ele remove as permissões
irrestritas e seus padrões, de modo que o PostgreSQL recusa o acesso a
`customer.email`, consultas com curinga que incluam essa coluna e leituras da
linha inteira de clientes. Colunas futuras não recebem acesso automático.
A aplicação .NET deve se conectar com esse papel, nunca como proprietária do
banco de dados.

O esquema cria o papel sem senha. O repositório não contém credenciais.
Um papel sem senha não pode usar `scram-sha-256` nem `md5` para autenticação.
Não aplique regras `trust` em `pg_hba.conf` a esse papel. Uma regra `trust` permite a conexão sem senha.

Antes que a aplicação se conecte, defina uma senha no prompt.
Assim, a senha não fica no histórico do shell.

```powershell
psql -h localhost -U postgres -d yuruna_demo -c "\password yuruna_agent_ro"
```

Em um convidado Yuruna, o script de configuração do banco de dados faz isso por
você: ele gera uma senha aleatória a cada execução (veja
[Integração com o Yuruna](#integração-com-o-yuruna)).

<a id="4286c679-0004"></a>

<a id="2--executar-a-aplicação-net"></a>

### 2 - Executar a aplicação .NET

```powershell
cd components/frontend/text-to-sql-ui
dotnet run
```

Depois abra <http://localhost:5080>.

A aplicação não tem senha padrão. Ela usa a conexão da primeira destas opções que
estiver definida e, se nenhuma estiver, interrompe a inicialização com uma
mensagem que cita as três:

1. `TEXT2SQL_PG_CONN`: uma string de conexão completa.
2. A chave de configuração `ConnectionStrings:Postgres`, por exemplo a partir de
   `dotnet user-secrets` ou da variável de ambiente `ConnectionStrings__Postgres`.
   O `appsettings.json` deliberadamente não traz string de conexão, para que a
   próxima opção continue acessível e nenhuma senha possa ser versionada ali.
3. `TEXT2SQL_PG_PASSWORD`: apenas a senha de `yuruna_agent_ro`. A aplicação então
   se conecta a `localhost` com esse papel, no banco `yuruna_demo`, e coloca a
   senha entre aspas quando necessário, quaisquer que sejam os caracteres dela.

```powershell
$passwordLabel = switch -Wildcard ($PSUICulture) {
    'pt*' { 'Senha' }
    'zh*' { '密码' }
    'he*' { 'סיסמה' }
    default { 'Password' }
}
$env:TEXT2SQL_PG_PASSWORD = Read-Host -MaskInput "yuruna_agent_ro`n$passwordLabel"
dotnet run
```

Ou informe a string inteira, trocando o marcador pela senha que você definiu:

```powershell
$env:TEXT2SQL_PG_CONN = "Host=localhost;Username=yuruna_agent_ro;Password=<password>;Database=yuruna_demo"
dotnet run
```

<a id="4286c679-0005"></a>

## O que a aplicação demonstra

Na página **Ask**, a linha do tempo do agente mostra quais etapas foram
executadas e onde o agente parou. Os exemplos enviam as perguntas a seguir.

| Legenda | Pergunta enviada | O que verificar |
| --- | --- | --- |
| Churn rate by plan tier in EMEA | `churn rate by plan tier in EMEA` | Filtrar por região de vendas e usar o código atual da categoria do plano, `tier_code`, no lugar de `plan_code`. |
| MRR by tier | `MRR by tier` | Agregar MRR em `plan_tier` e `subscription`. A ARR é 12 vezes a MRR. |
| Active subscriptions by region | `active subscriptions by region` | Verificar se `canceled_at` é NULL. |
| Top 10 customers by total invoiced | `top 10 customers by invoice` | Somar as faturas por cliente e ordenar do maior para o menor sem selecionar `customer.email`. |
| drop table customer | `drop table customer` | O cliente baseado em regras retorna o motivo da recusa na geração de SQL, antes da validação estática. |

**Schema** (`/Schema`) exibe os comentários das tabelas, as colunas que aceitam nulos e as FKs de saída.
**About** descreve as etapas e o papel de somente leitura do agente.

<a id="4286c679-0006"></a>

## Mapa da arquitetura

| Etapa | Implementação |
| --- | --- |
| Recuperação do esquema | `Services/SchemaCatalog.cs` seleciona a fatia de esquema. |
| Geração de SQL | `Services/OllamaLlmClient.cs`, `Services/ClaudeLlmClient.cs` ou `Services/RuleBasedSqlGenerator.cs` gera o SQL e as notas de planejamento do modelo ou um motivo de recusa. |
| Validação estática | O validador de SQL (`Services/SqlValidator.cs`) verifica a instrução e aplica o limite de linhas do resultado. |
| Verificação de cardinalidade com EXPLAIN | O validador de SQL ainda pode rejeitar o SQL validado estaticamente se o plano exceder o limite de linhas estimadas. |
| Execução da consulta | `Services/AgentOrchestrator.cs` executa a consulta com um tempo limite por instrução. |

A linha do tempo do agente em `Pages/Index.cshtml` diferencia sucesso, recusa
e falha. Um erro HTTP da API do modelo ou a superação do limite de requisições é uma falha.

<a id="4286c679-0007"></a>

### Notas dos serviços

Os comentários de cada serviço remetem a estas descrições (`https://yuruna.link/4286c679-0007`).

**`Program.cs`** conecta a interface Razor Pages, o `DataSource` do Npgsql para acesso somente leitura ao PostgreSQL
e os serviços do agente (`SchemaCatalog`, `SqlValidator` e `AgentOrchestrator`).
Se `USE_LOCAL_MODEL` tiver um valor, o orquestrador usará o Ollama.
Se apenas `ANTHROPIC_API_KEY` tiver um valor, o orquestrador usará o Claude.
O cliente padrão usa regras locais.

**`Services/PostgresConnectionString.cs`** seleciona a string de conexão
(veja [Executar a aplicação .NET](#2--executar-a-aplicação-net)).
A aplicação não tem senha padrão. Sem as configurações de conexão, a inicialização falha.

**`Services/ISqlGenerator.cs`** define a interface de 3 geradores.
O método `GenerateSqlAsync` recebe uma pergunta e um recorte do esquema.
O recorte inclui as tabelas referenciadas pelas chaves estrangeiras (FKs).
O método retorna SQL ou uma recusa com justificativa.

**`Services/RuleBasedSqlGenerator.cs`** usa regras para gerar SQL offline sem uma chave de API.
Retorna SQL e um plano para a interface ou o motivo de uma recusa.
Aceita perguntas sobre os seguintes itens.

- Taxa de cancelamento por nível de plano na região EMEA ou por canal de aquisição
- MRR e ARR por nível
- Assinaturas ativas por região
- Novos cadastros por mês
- Os 10 clientes com os maiores valores totais faturados
- A lista de tabelas

**`Services/SchemaCatalog.cs`** lê `pg_class`, `information_schema` e `pg_constraint` na primeira solicitação.
Mantém em memória os comentários das tabelas, os nomes, tipos e a nulabilidade das colunas e as FKs de saída.
Não coleta amostras de valores nem grava arquivos auxiliares.

O método `GetRelevantSchemaAsync(question, k)` compara os tokens da pergunta com nomes e comentários.
Uma correspondência exata com o nome de uma tabela ou coluna recebe uma pontuação maior.
O método seleciona no máximo `k` tabelas. O padrão é 6.
Se nenhuma pontuação for positiva, começa com `customer`, `subscription`, `plan_tier` e `churn_event`.
Acrescenta as tabelas referenciadas pelas FKs de saída e formata o recorte sem limite de bytes.

O exemplo usa as mesmas regras offline em cada solicitação.
Um sistema de produção pode usar um índice vetorial como o pgvector ou um serviço hospedado.
Para solicitações simultâneas, o serviço carrega os metadados do esquema do banco de dados uma única vez. Se o carregamento for bem-sucedido, o cache guardará o resultado.
Se o carregamento falhar, a próxima solicitação tentará novamente. O cancelamento por um cliente não invalida o cache.

**`Services/SqlValidator.cs`** implementa o validador de SQL.
Na validação estática, `SqlQueryPolicy` não usa dependências externas.
Aceita uma única instrução `SELECT` ou `WITH ... SELECT`.

- A política rejeita comandos DDL e DML que alteram dados ou o esquema.
- Rejeita comentários e pontos e vírgulas entre instruções.
- A consulta deve nomear as colunas. Essas colunas não podem conter informações pessoais. A política rejeita curingas e linhas inteiras.
- Acrescenta um `LIMIT` no nível superior ou reduz o limite existente conforme necessário. Mantém o `ORDER BY` original.

A verificação de cardinalidade com EXPLAIN compara a estimativa de linhas de cada nó do plano JSON com `Agent:ExplainRefuseRows`.
Se a estimativa de um nó ultrapassar esse limite, o validador rejeitará o plano.
Um `LIMIT` externo não oculta o tamanho de uma varredura, ordenação ou entrada de junção.
A linha do tempo mostra erros em conexões, transações e planos.
O cancelamento pelo chamador continua sendo um cancelamento.

A política lê tokens SQL entre aspas. Pode rejeitar expressões válidas porque implementa apenas parte da sintaxe do PostgreSQL.
O papel do banco de dados também controla o acesso às colunas independentemente da validação estática.

**`Services/ClaudeLlmClient.cs`** usa a Messages API da Anthropic e ferramentas
para geração estruturada de SQL. Retorna um `SqlDecision` com `Sql`,
`PlanText` (notas de planejamento do modelo), `Refused` e `RefusalReason`.

**`Services/OllamaLlmClient.cs`** usa um servidor Ollama local e um modelo de programação como `qwen3-coder`.
O endereço padrão é `http://127.0.0.1:11434`.
A variável `USE_LOCAL_MODEL` seleciona esse cliente. A variável `OLLAMA_HOST` altera apenas o endereço.
Com um modelo local, o esquema e as perguntas permanecem no dispositivo.

O orquestrador examina cada `SqlDecision` de qualquer implementação de `ISqlGenerator`.
Se o cliente aceitar a pergunta, deverá fornecer uma instrução SQL.
Uma recusa (`Refused=true`) deve incluir um motivo e nenhum SQL.
Se uma solicitação ao modelo falhar, o cliente lançará `LlmClientException`.

O prazo para novas tentativas inclui o tempo das solicitações, da leitura das respostas e das pausas entre tentativas.
O Claude dispõe de 90 segundos. O Ollama dispõe de 240 segundos.
Cada cliente tem regras próprias para erros HTTP temporários.
Ele libera as mensagens após cada tentativa e o cliente HTTP no encerramento.

Se a API do modelo retornar HTTP 429, o código do último erro será `rate-limit`.
O erro também pode indicar um tempo limite, problema de transporte, outro status HTTP, prazo esgotado ou erro de análise.
O registro `LlmClientException.Failure` informa a dependência (`anthropic` ou `ollama`), o host, o último erro e o último status HTTP.
Também informa o número de solicitações, o tempo decorrido e se o prazo expirou.
O campo do host exclui credenciais e consultas da URL. O campo `InnerException` conserva a última exceção.

O cliente registra um aviso para cada nova tentativa.
O orquestrador registra a falha final uma vez e a salva em `AgentRun.Failure`.
Se o chamador cancelar uma solicitação, o cliente lançará `OperationCanceledException`.

Os recursos .NET fornecem mensagens de serviço em inglês, português do Brasil, chinês simplificado e hebraico.
O ASP.NET Core seleciona o idioma a partir da solicitação. Uma das fontes é `Accept-Language`.
Para outros idiomas, usa o inglês.
Os comentários dos recursos identificam as traduções automáticas e os hashes de origem.
Os rótulos das páginas permanecem em inglês.

No diretório `example/text-to-sql`, execute
`dotnet run --project tests/ServiceContracts.Tests` para verificar o parser,
os prazos, os detalhes de falha, o cancelamento, o descarte, a localização, a
resolução da string de conexão e a indisponibilidade do banco. O mesmo programa
falha quando qualquer arquivo do exemplo contém uma senha de banco de dados
literal.
Defina `SERVICE_CONTRACT_DATABASE` como a conexão de um PostgreSQL descartável para
acrescentar verificações reais de EXPLAIN e cache compartilhado. Esses testes não
chamam APIs de modelos.

**`Services/AgentOrchestrator.cs`** coordena cada etapa e registra a duração,
o status e as notas para a linha do tempo do agente.
O `SqlResultReader` limita, de forma
independente, as linhas retornadas a `Agent:MaxRowsReturned`, inclusive nos
casos de FETCH WITH TIES e limites definidos por expressões, preservando a
ordenação do banco de dados e os resultados menores.

<a id="4286c679-0008"></a>

## Integração com o Yuruna

O Secret TLS do ingress do text-to-SQL (`text-to-sql-ui-tls-secret`) e o
Secret TLS do pod do text-to-SQL (`text-to-sql-ui-pod-cert`) contêm certificados
distintos. O Secret de banco de dados do text-to-SQL (`text-to-sql-db`) contém
a senha do papel de somente leitura do agente. O pod recebe o endereço IP do nó
do banco de dados em `HOST_IP` por meio de `status.hostIP`.

Assim como no [exemplo de site](../../../../example/website/README.md), a aplicação fica em `components/frontend/<app>/`.
Os arquivos em `config/localhost/{resources,components,workloads}.yml` controlam as 3 fases da implantação.

Um contêiner de software executa o Text-to-SQL em um pod do Kubernetes.
A imagem do contêiner contém a aplicação e suas dependências.
Durante o `Publish-Component`, o Docker compila a imagem a partir de `components/frontend/text-to-sql-ui/Dockerfile`.

Durante o `Deploy-Workload`, o `Set-TlsCertificateSecret.ps1` cria o Secret do certificado do pod.
Veja [Certificado de desenvolvimento](#certificado-de-desenvolvimento).
Depois, o `Set-DatabaseSecret.ps1` cria `text-to-sql-db` para a senha do banco de dados.
O [chart do Helm](../../../../example/text-to-sql/workloads/frontend/text-to-sql-ui/) implanta o pod e o ingress TLS.

O pod usa `secretKeyRef` para ler a senha em `TEXT2SQL_PG_PASSWORD`.
A implantação usa essa senha e `status.hostIP` para montar `TEXT2SQL_PG_CONN`.
O pod se conecta ao PostgreSQL no host pela rede de pods.

O script `test/ubuntu.server.24/ubuntu.server.24.workload.k8s.text-to-sql.db.sh` prepara o banco de dados.
Define `ssl = off` e configura `listen_addresses` e `pg_hba` para o CIDR dos pods.
Cria `yuruna_demo` e carrega [o esquema](../../../../example/text-to-sql/db/schema.sql).
O esquema cria o papel somente leitura `yuruna_agent_ro` sem senha.
Cada execução cria uma senha aleatória para esse papel com `openssl rand -hex 24`.

O script envia a senha ao `psql` pela entrada padrão.
Somente o teste de login usa `PGPASSWORD`.
A senha não aparece nos argumentos de comandos, na saída nem no rastreamento de `set -x`.
O script salva uma linha em `~/.text-to-sql/agent_ro.password` para o usuário do convidado.
O diretório tem modo 700 e o arquivo, modo 600.

O script `Set-DatabaseSecret.ps1` lê esse arquivo ou o arquivo especificado em `-SidecarFile`.
Se o arquivo não existir ou estiver vazio, o script para e identifica o arquivo e a etapa de configuração.

Para implantar a partir de outra máquina, grave primeiro a senha do papel em uma única linha nesse arquivo.
Use apenas letras, dígitos e `. _ ~ + / -`.
O Kubernetes insere a senha na string de conexão.
Outros caracteres podem acrescentar ou alterar palavras-chave da conexão.

A [carga de trabalho de teste](../../../../example/text-to-sql/test/) executa um ciclo completo em um nó convidado sem intervenção do operador.
A sequência `.baseline` instala o Kubernetes e salva um snapshot.
A sequência `.test` restaura o snapshot, configura o PostgreSQL, implanta a aplicação e verifica o `HTTP 200`.

A linha de base usa diretamente a sequência de inicialização (`start.guest`).
A carga de trabalho geral do convidado também instala um JDK, o SDK do .NET e o VS Code.
O Docker compila essa aplicação sem essas ferramentas no convidado.
A fase de atualização fornece o PowerShell e os checkouts do framework e do projeto.

A configuração do banco de dados desativa o xtrace para operações com senhas. Depois, restaura a configuração anterior de rastreamento.
A senha passa por comandos internos do shell, pela entrada padrão e por arquivos acessíveis apenas ao proprietário.

Antes de `ALTER ROLE`, a sessão do PostgreSQL desativa os logs de instruções, duração e instruções com erros.
O script remove a senha dos erros do `psql` porque podem incluir SQL.
Cada execução substitui o arquivo de senha e define o modo 700 no diretório.
O usuário do teste se torna proprietário mesmo que a configuração seja executada como root.

As regras de autenticação usam `scram-sha-256` para o CIDR dos pods do Flannel e redes conectadas diretamente (`samenet`).
O endereço de origem pode ser o IP do pod ou do nó.
O teste TCP final usa a senha salva e a rota para `status.hostIP:5432`.
Após a reinicialização do cluster, o teste faz no máximo 5 tentativas com intervalos de 2 segundos.
Se o endereço for desconhecido ou o login falhar, a etapa para.
A página pode retornar HTTP 200 mesmo que todas as consultas falhem.

O contêiner usa a mesma seleção de `ISqlGenerator` da execução local.
Um valor em `USE_LOCAL_MODEL` seleciona o Ollama primeiro.
Se apenas `ANTHROPIC_API_KEY` tiver um valor, a aplicação usará o Claude.
Se as 2 variáveis não tiverem valor, o gerador usará regras locais offline.

<a id="4286c679-0009"></a>

### Certificado de desenvolvimento

A imagem não contém certificado nem senha. A carga de trabalho do Ubuntu
define `YURUNA_EXAMPLE_SELF_SIGNED_CERT=1` para dispensar o teste do PFX
de desenvolvimento e emitir, ao implantar o aplicativo, um certificado
que pode ser descartado depois do uso.

Para uma compilação manual com um certificado de desenvolvimento, crie o certificado **antes** da compilação.
Durante o `Publish-Component`, o script `Assert-DevelopmentTlsCertificate.ps1` tenta abrir `$HOME/.aspnet/https/aspnetapp.pfx`.
Ele usa a senha de `ASPNETCORE_Kestrel__Certificates__Default__Password`.
Se a variável não tiver valor, o script lerá `~/.aspnet/https/aspnetapp.pfx.password`.
Somente o proprietário pode ler esse arquivo.
Se o certificado não abrir, o script para e exibe o comando a executar.

O comando `Deploy-Workload` executa `Set-TlsCertificateSecret.ps1`.
Esse script exporta o certificado com uma nova senha para o Secret `text-to-sql-ui-pod-cert`.
O chart monta o certificado em `/https` e lê a senha por `secretKeyRef`.

```powershell
dotnet dev-certs https --check --trust              # check
mkdir $HOME/.aspnet/https
$env:ASPNETCORE_Kestrel__Certificates__Default__Password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
dotnet dev-certs https -ep $HOME/.aspnet/https/aspnetapp.pfx -p $env:ASPNETCORE_Kestrel__Certificates__Default__Password
dotnet dev-certs https --trust
```

Se aparecer "A valid HTTPS certificate is already present" -> execute `dotnet dev-certs https --clean` e tente novamente.

O [README do componente website](../../../../example/website/components/frontend/website/README.md#development-certificate)
explica o projeto e os comandos para confirmar que a imagem não contém nenhuma chave.
Também fornece informações sobre o certificado temporário da carga de trabalho do convidado.

Cada exemplo usa a cópia de `Example.Build.psm1` no contexto de compilação para certificados e imagens base.
Você pode copiar e compilar cada exemplo de forma independente.
Após alterar [o módulo de origem](../../../../tools/Example.Build.psm1),
execute `pwsh tools/Sync-ExampleBuildModule.ps1` na raiz do repositório.
Use `-Check` para comparar as 2 cópias sem alterar os arquivos.

**Verificação local**

O executável de testes da política e do leitor de resultados não tem
dependências externas: ele vincula as fontes reais de produção e tem como alvo
o .NET 10, como a aplicação. Na raiz do repositório:

```powershell
dotnet run --project example/text-to-sql/tests/SqlPolicy.Tests
pwsh tools/Invoke-ExampleBuildTest.ps1
pwsh example/text-to-sql/tests/Invoke-DatabaseSecretTest.ps1
python example/text-to-sql/tests/db_script_contracts.py
```

Os 2 últimos testes usam substitutos para `kubectl`, `sudo` e `psql` para examinar as senhas do banco de dados.
Cada execução deve usar uma senha diferente.
A senha não deve aparecer nos argumentos, fluxos de saída nem rastreamentos de `set -x`.
Somente a entrada padrão e `PGPASSWORD` para o teste de login podem fornecer a senha ao `psql`.
O script do Secret deve ler a senha de um arquivo acessível apenas ao proprietário.

Os testes usam `pwsh` e `python`. Eles funcionam sem cluster ou PostgreSQL.
Se `helm` e `powershell-yaml` estiverem disponíveis, os testes também examinarão o chart.

O teste em Python copia o script do convidado para uma raiz temporária e ajusta os caminhos absolutos para essa raiz.
Substitutos de `sudo`, `psql`, `getent`, `chmod` e comandos relacionados registram os argumentos e a entrada padrão.
O teste executa `openssl` sem um substituto.
No Windows, usa `usr/bin/bash.exe` do Git para Windows.
O wrapper `bin/bash.exe` coloca comandos do sistema antes dos substitutos no `PATH`.

Para selecionar outro executável Bash, defina `DB_SCRIPT_BASH`.
Para testar uma cópia diferente de `example/text-to-sql`, defina `TEXT_TO_SQL_ROOT`.

Depois de carregar o esquema em um banco PostgreSQL descartável, verifique as
permissões do papel e o esquema que ele pode ler, usando o proprietário do banco:

```powershell
psql -v ON_ERROR_STOP=1 -h localhost -U postgres -d yuruna_demo -f example/text-to-sql/db/test-agent-permissions.sql
```

O teste de banco verifica tentativas de acesso direto, por curinga, a linhas
inteiras, por JSON e de escrita, além de agregações seguras, introspecção de
colunas e chaves estrangeiras. A configuração do banco no convidado executa
essa verificação automaticamente após carregar o esquema.

<a id="4286c679-000a"></a>

## Arquivos

```
example/text-to-sql/
+-- README.md                        <- this file
+-- db/
|   +-- schema.sql                   <- PostgreSQL schema + seed data
+-- config/
|   +-- localhost/                   <- resources - components - workloads (three-phase config)
+-- workloads/
|   +-- frontend/text-to-sql-ui/     <- helm chart (pod + TLS ingress)
+-- test/                            <- guest-Kubernetes deployment test
+-- tests/                           <- contract tests (C#, Python, PowerShell)
+-- components/
    +-- frontend/
        +-- text-to-sql-ui/
            +-- text-to-sql-ui.csproj
            +-- Program.cs
            +-- Dockerfile
            +-- .dockerignore         <- keeps *.pfx and other key files out of every build stage
            +-- Assert-DevelopmentTlsCertificate.ps1 <- checks that the dev cert opens (nothing is copied)
            +-- Set-TlsCertificateSecret.ps1         <- creates the pod certificate Secret with a generated password
            +-- Set-DatabaseSecret.ps1               <- creates the database password Secret from the file the DB setup step writes
            +-- Publish-BaseContainerImage.ps1       <- pushes the Dockerfile's base images to the local registry
            +-- appsettings*.json
            +-- Properties/launchSettings.json
            +-- Pages/                <- Index - Schema - About - Error - Layout
            +-- Services/             <- ISqlGenerator - SchemaCatalog - SqlValidator
            |                            - AgentOrchestrator - RuleBasedSqlGenerator
            |                            - ClaudeLlmClient - OllamaLlmClient
            +-- wwwroot/css/site.css
```

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Última revisão: 2026.12.18

Voltar para [yuruna-project](../../../../README.md) - [Yuruna](https://yuruna.com)
