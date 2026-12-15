<a id="4286c679-0001"></a>

<a id="exemplo-text-to-sql-do-yuruna"></a>

# Yuruna Text-to-SQL

> **Status: versão inicial.** Roda localmente contra o PostgreSQL e
> implanta pelo modelo completo de três fases do Yuruna (`Deploy-Resource` /
> `Publish-Component` / `Deploy-Workload`); veja
> [Integração com o Yuruna](#integração-com-o-yuruna) abaixo. O Claude
> é ativado quando `ANTHROPIC_API_KEY` não está vazia e `USE_LOCAL_MODEL` está vazia ou não foi definida.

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

O papel é criado sem senha, portanto nenhum arquivo do repositório contém uma
credencial. Um papel com permissão de login e sem senha não consegue se autenticar
por `scram-sha-256` nem por `md5` (uma regra `trust` no `pg_hba.conf` ainda o
admitiria, então mantenha uma regra assim longe desse papel). Defina uma senha
antes de a aplicação se conectar; o prompt a mantém fora do histórico do shell:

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
$env:TEXT2SQL_PG_PASSWORD = Read-Host -MaskInput "yuruna_agent_ro password"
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

Notas de design por serviço, referenciadas a partir dos comentários no
topo dos arquivos (`https://yuruna.link/4286c679-0007`).

**`Program.cs`** -- host mínimo de Razor Pages. Três coisas são
conectadas: Razor Pages para a interface de chat, um `DataSource` do
Npgsql para a conexão somente leitura com o PostgreSQL e os serviços do
agente (SchemaCatalog -> SqlValidator -> AgentOrchestrator). O
orquestrador usa por padrão o cliente baseado em regras.
Uma `USE_LOCAL_MODEL` não vazia seleciona o Ollama; caso contrário, uma
`ANTHROPIC_API_KEY` não vazia seleciona o Claude pela mesma interface `ISqlGenerator`.
`Services/PostgresConnectionString.cs` escolhe a string de conexão (veja
[Executar a aplicação .NET](#2--executar-a-aplicação-net)) e interrompe a
inicialização em vez de recorrer a uma senha embutida.

**`Services/ISqlGenerator.cs`** -- o contrato da interface: `GenerateSqlAsync`
recebe a pergunta mais a fatia de esquema expandida por FK e retorna ou
uma string SQL ou uma recusa com um motivo. Existem três implementações
para que o exemplo rode de forma reproduzível com ou sem uma dependência
de LLM: `RuleBasedSqlGenerator` (determinístico, offline, sem chave de API),
`ClaudeLlmClient` (Messages API da Anthropic com uso de ferramentas) e
`OllamaLlmClient` (servidor Ollama local, ativado por `USE_LOCAL_MODEL`).

**`Services/RuleBasedSqlGenerator.cs`** é o gerador de SQL offline baseado em regras para
geração de SQL. Cobre a taxa de churn por categoria do plano
na EMEA ou por canal de origem dos clientes, MRR e ARR por tier, assinaturas
ativas por região, novas adesões mensais, principais clientes por valor de
fatura e listagens de tabelas. Cada correspondência retorna o SQL e um plano
para a interface. Em caso de recusa, retorna o motivo.

**`Services/SchemaCatalog.cs`** recupera o esquema.
Na primeira solicitação em tempo de execução, inspeciona `pg_class`,
`information_schema` e `pg_constraint` para montar em memória comentários das
tabelas, metadados por coluna (nome, tipo, aceita nulo) e arestas de chaves
estrangeiras de saída. Não coleta valores de amostra nem grava um arquivo paralelo.
`GetRelevantSchemaAsync(question, k)` pontua os tokens da pergunta em relação aos
nomes de tabelas, nomes de colunas e comentários, atribuindo maior peso às
correspondências exatas com nomes de tabelas e colunas. Seleciona até `k` tabelas
correspondentes (padrão 6); quando nenhuma tem pontuação positiva, parte de
`customer`, `subscription`, `plan_tier` e `churn_event`. Acrescenta os vizinhos
diretos ligados pelas FKs de saída e formata a fatia de esquema sem limite de
tamanho em bytes. Um sistema em produção usaria um índice vetorial de verdade
(pgvector ou um armazenamento hospedado); mantê-lo determinístico
mantém o exemplo offline e reproduzível. Carregamentos bem-sucedidos do catálogo
são compartilhados e armazenados em cache; uma falha permite nova tentativa na
próxima solicitação. Chamadores simultâneos compartilham um carregamento, e o
cancelamento de um deles não invalida o cache compartilhado.

**`Services/SqlValidator.cs`** implementa o validador de SQL.
Sua política `SqlQueryPolicy`, sem dependências externas, exige: (1) exatamente
uma instrução, que deve ser um SELECT (ou `WITH ... SELECT`) -- verbos DDL/DML
são rejeitados; (2) nenhum ponto e vírgula no meio da consulta (instruções
empilhadas); (3) nenhum comentário que possa ocultar um payload; (4) projeções
explícitas sem dados pessoais identificáveis, rejeitando leituras com curinga
ou de linhas inteiras; (5) um LIMIT no nível superior, acrescentado quando
ausente ou limitado quando presente, sem mover o ORDER BY escrito pelo autor.
A verificação de cardinalidade com EXPLAIN recusa o plano se qualquer nó
ultrapassar o limite de linhas estimadas (`Agent:ExplainRefuseRows`).
Ela percorre o plano JSON recursivamente, portanto um LIMIT externo não
oculta uma entrada grande de varredura, ordenação ou junção. A estimativa
mede linhas. Falhas de conexão, transação e formato do plano aparecem na
linha do tempo do agente. O cancelamento do chamador continua sendo cancelamento.
A política
reconhece os tokens do texto SQL entre aspas, mas rejeita conservadoramente
algumas expressões válidas; ela não é um parser completo do PostgreSQL.
As permissões de coluna do papel do banco de dados controlam o acesso aos
dados independentemente dessas verificações estáticas.

**`Services/ClaudeLlmClient.cs`** usa a Messages API da Anthropic e ferramentas
para geração estruturada de SQL. Retorna um `SqlDecision` com `Sql`,
`PlanText` (notas de planejamento do modelo), `Refused` e `RefusalReason`.

**`Services/OllamaLlmClient.cs`** -- `ISqlGenerator` local-first apoiado em
um servidor Ollama (padrão `http://127.0.0.1:11434`) executando um modelo
de código local (por exemplo, `qwen3-coder`); ativado por `USE_LOCAL_MODEL`.
`OLLAMA_HOST` substitui o endpoint; não seleciona o cliente. A geração local
mantém o esquema e as perguntas no dispositivo em vez de chamar uma API de
terceiros. Espelha o contrato de
saída estruturada do `ClaudeLlmClient`: um `Refused=true` interpretado é
um `SqlDecision` normal, e todos os outros modos de falha lançam
`LlmClientException`. Uma decisão aceita deve conter SQL não vazio; uma recusa
exige um motivo e nenhum SQL. O orquestrador valida esse contrato também para
implementações alternativas. Ambos os clientes HTTP compartilham um prazo total
de novas tentativas (Claude: 90 segundos; Ollama: 240 segundos), incluindo a leitura
do corpo e os intervalos entre tentativas, mantendo as respectivas políticas de
status transitórios. As mensagens de cada tentativa são descartadas, e o
encerramento do singleton descarta o cliente HTTP que ele criou.
Uma chamada que falha nunca se reduz a um prazo: `LlmClientException.Failure`
registra a dependência (`anthropic` ou `ollama`) e seu host, o tipo do último erro
(tempo esgotado, transporte, status HTTP, limite de taxa, cancelada pelo orçamento
ou interpretação) com o último status HTTP, o número de tentativas, o tempo
decorrido e se o orçamento acabou, e a última exceção permanece como
`InnerException`. Cada nova tentativa é registrada como aviso; o orquestrador
registra a falha final uma vez e a mantém na execução como `AgentRun.Failure`. O
cancelamento feito pelo próprio chamador nunca é convertido: ele se propaga como
`OperationCanceledException`. Os nomes de host não incluem credenciais nem a query
de uma URL configurada.

Os novos diagnósticos de serviço usam recursos padrão do .NET em inglês, português
brasileiro, chinês simplificado e hebraico. A localização da solicitação seleciona
a cultura pelos provedores normais do ASP.NET Core, incluindo `Accept-Language`;
idiomas não suportados usam inglês. Os comentários dos recursos traduzidos registram
a origem automática e os hashes do texto-fonte. Os rótulos da interface
estão em inglês.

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

Este exemplo segue o mesmo padrão de pastas que
[`example/website`](../../../../example/website/README.md) -- `components/frontend/<app>/` --
e é implantado pelo modelo de três fases do Yuruna. As peças estão no lugar:

- `config/localhost/{resources,components,workloads}.yml` conduzem as
  três fases.
- `components/frontend/text-to-sql-ui/Dockerfile` compila a imagem de
  contêiner durante o `Publish-Component`.
- O chart do Helm em
  [`workloads/frontend/text-to-sql-ui/`](../../../../example/text-to-sql/workloads/frontend/text-to-sql-ui/)
  o implanta no Kubernetes (pod + ingress TLS) durante o `Deploy-Workload`, depois
  que `Set-TlsCertificateSecret.ps1` cria o Secret do certificado do pod (veja
  [Certificado de desenvolvimento](#certificado-de-desenvolvimento)) e
  `Set-DatabaseSecret.ps1` cria o Secret `text-to-sql-db`, que guarda a senha do
  banco de dados. O pod lê essa senha por `secretKeyRef` para
  `TEXT2SQL_PG_PASSWORD`, e a implantação monta `TEXT2SQL_PG_CONN` a partir dela,
  apontando para `status.hostIP` (o nó), para que o pod alcance o PostgreSQL do
  nó pela rede de pods.
- `test/ubuntu.server.24/ubuntu.server.24.workload.k8s.text-to-sql.db.sh`
  sobe o banco de dados do nó: força `ssl = off`, abre
  `listen_addresses`/`pg_hba` para o CIDR dos pods, cria `yuruna_demo` e
  carrega [`db/schema.sql`](../../../../example/text-to-sql/db/schema.sql) (que também cria, sem senha, o papel somente
  leitura `yuruna_agent_ro` com o qual a aplicação se conecta). A cada execução,
  o script gera uma nova senha aleatória (`openssl rand -hex 24`) para esse
  papel. A senha chega ao `psql` pela entrada padrão quando é definida, e por
  `PGPASSWORD` na única verificação de login, portanto não aparece em nenhuma
  lista de argumentos, linha de saída nem rastreamento de `set -x`. Uma cópia
  fica em `~/.text-to-sql/agent_ro.password` do usuário do convidado (diretório
  com modo 700, arquivo com modo 600, uma linha). O
  `Set-DatabaseSecret.ps1` lê esse arquivo, ou o arquivo indicado pelo parâmetro
  `-SidecarFile`, e para com uma mensagem que cita o arquivo e esta etapa de
  configuração quando ele não existe ou está vazio. Para implantar a partir de
  outra máquina, escreva antes a senha do papel em uma única linha nesse arquivo,
  usando apenas letras, dígitos e `. _ ~ + / -`: o Kubernetes a substitui na
  string de conexão, onde outros caracteres acrescentariam ou alterariam
  palavras-chave da conexão.
- A carga de trabalho [`test/`](../../../../example/text-to-sql/test/) exercita o ciclo inteiro em um nó
  Kubernetes convidado -- a sequência `.baseline` instala o Kubernetes e faz
  um checkpoint dele; a sequência `.test` restaura esse checkpoint, configura
  o PostgreSQL, implanta e verifica `HTTP 200`. Ambas rodam sem supervisão.

A sequência de base encadeia `start.guest` diretamente. A carga de trabalho
geral do convidado também instala um JDK, o .NET SDK e o VS Code. Esta
implantação compila a aplicação dentro do Docker e não precisa dessas
ferramentas no convidado. A etapa de atualização já deixa o PowerShell e as
cópias dos repositórios do framework e do projeto disponíveis.

A configuração do banco desativa o xtrace ao lidar com senhas e depois restaura
o estado de rastreamento do chamador. As senhas passam por comandos internos do
shell, pela entrada padrão e por arquivos acessíveis apenas ao proprietário.
Antes de `ALTER ROLE`, a sessão do PostgreSQL desativa o registro de instruções,
de duração e de instruções com erro; os erros do `psql` são capturados e têm os
segredos ocultados, pois podem repetir o SQL enviado. Cada execução substitui o
arquivo de senha e restringe um diretório existente ao modo 700, devolvendo a
propriedade ao usuário do executor de testes mesmo quando a configuração roda
como root.

As regras de autenticação aceitam o CIDR dos pods do Flannel e as redes
diretamente conectadas (`samenet`) usando `scram-sha-256`, cobrindo endereços de
origem tanto de pods quanto de nós. A verificação TCP final segue a rota do pod
para `status.hostIP:5432` com a senha armazenada. Uma falha nessa verificação
interrompe a etapa, pois a interface ainda serviria HTTP 200 enquanto todas as
consultas no pod falhariam; cinco tentativas com dois segundos de intervalo dão
tempo para o listener do cluster reiniciado subir, e um endereço de nó que não
pode ser determinado também faz a etapa falhar.

A mesma seleção de `ISqlGenerator` vale no contêiner implantado: uma
`USE_LOCAL_MODEL` não vazia seleciona primeiro o Ollama; caso contrário, defina
`ANTHROPIC_API_KEY` para rodar com o Claude, ou deixe ambas indefinidas para
rodar o gerador de SQL offline baseado em regras.

<a id="4286c679-0009"></a>

### Certificado de desenvolvimento

A imagem não contém certificado nem senha. A carga de trabalho do Ubuntu
define `YURUNA_EXAMPLE_SELF_SIGNED_CERT=1` para dispensar o teste do PFX
de desenvolvimento e emitir, ao implantar o aplicativo, um certificado
que pode ser descartado depois do uso.

Para compilar manualmente com um certificado de desenvolvimento, gere o
certificado **antes** da compilação. O `Publish-Component` executa
`Assert-DevelopmentTlsCertificate.ps1`, que verifica se `$HOME/.aspnet/https/aspnetapp.pfx`
abre com a senha de `ASPNETCORE_Kestrel__Certificates__Default__Password` ou,
quando ela não está definida ou está vazia, com a senha do arquivo ao lado do PFX.
Ele falha de forma explícita, com o comando exato a ser executado, quando o
certificado não pode ser aberto. Em seguida o `Deploy-Workload` executa `Set-TlsCertificateSecret.ps1`, que
exporta esse certificado novamente, com uma senha recém-gerada, para o Secret
`text-to-sql-ui-pod-cert`; o chart monta o certificado em `/https` e lê a senha
por `secretKeyRef`. Nesse processo manual, a senha pode ficar em
`~/.aspnet/https/aspnetapp.pfx.password` (legível somente pelo
proprietário), e o exemplo lê esse arquivo quando
`ASPNETCORE_Kestrel__Certificates__Default__Password` não está definida ou está vazia.

```powershell
dotnet dev-certs https --check --trust              # check
mkdir $HOME/.aspnet/https
$env:ASPNETCORE_Kestrel__Certificates__Default__Password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
dotnet dev-certs https -ep $HOME/.aspnet/https/aspnetapp.pfx -p $env:ASPNETCORE_Kestrel__Certificates__Default__Password
dotnet dev-certs https --trust
```

Se aparecer "A valid HTTPS certificate is already present" -> execute `dotnet dev-certs https --clean` e tente novamente.

O projeto, o certificado descartável escolhido pela carga de trabalho do
convidado e os comandos que provam que uma imagem não leva
nenhuma chave estão no
[README do componente website](../../../../example/website/components/frontend/website/README.md#development-certificate).

Os scripts de certificado e de preparação das imagens carregam a cópia de
`Example.Build.psm1` incluída no próprio contexto de compilação. A fonte
canônica fica em [`tools/Example.Build.psm1`](../../../../tools/Example.Build.psm1);
após editá-la, execute `pwsh tools/Sync-ExampleBuildModule.ps1` na raiz do
repositório. `-Check` verifica as duas cópias sem gravar alterações. Cada
exemplo continua podendo ser copiado e compilado de forma independente.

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

Os dois últimos verificam o fluxo da senha do banco de dados com substitutos para
`kubectl`, `sudo` e `psql`: a senha deve ser diferente a cada execução e ficar
fora de toda lista de argumentos, fluxo de saída e rastreamento de `set -x`,
chegar ao `psql` apenas pela entrada padrão (ou por `PGPASSWORD` na verificação
de login) e ser guardada em um arquivo acessível só ao proprietário, que o
script do Secret lê de volta. Eles precisam
de `pwsh` e `python` (no Windows, do `usr\bin\bash.exe` do Git for Windows) e
acrescentam as verificações do chart quando o `helm` e o módulo `powershell-yaml`
estão instalados. Não é preciso cluster nem PostgreSQL.

O teste do banco de dados em Python copia o script real do convidado para um
diretório raiz descartável e reescreve seus caminhos absolutos para esse local.
Os substitutos de `sudo`, `psql`, `getent`, `chmod` e comandos relacionados
registram os argumentos e a entrada padrão; o `openssl` é executado normalmente.
No Windows, o teste usa o `usr/bin/bash.exe` do Git for Windows; o inicializador
`bin/bash.exe` colocaria os comandos reais antes dos substitutos no `PATH`.
Defina `DB_SCRIPT_BASH` para selecionar outro executável do Bash ou
`TEXT_TO_SQL_ROOT` para selecionar uma cópia alterada de `example/text-to-sql`
ao verificar os contratos.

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

Última revisão: 2026.12.14

Voltar para [yuruna-project](../../../../README.md) - [Yuruna](https://yuruna.com)
