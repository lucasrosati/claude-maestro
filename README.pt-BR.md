# Claude Maestro: Orquestracao Multi-Agente para Claude Code

> **Rode multiplos agentes Claude Code em paralelo, cada um no seu painel tmux com um git worktree isolado.** Um script. Sem frameworks. Sem flags experimentais.

Coloque um shell script no seu projeto. Ganhe agentes paralelos com file locking, mensagens entre agentes e gerenciamento automatico de branches — zero configuracao.

---

## Indice

1. [O Problema](#o-problema)
2. [A Solucao](#a-solucao)
3. [Como Funciona](#como-funciona)
4. [Setup (1 minuto)](#setup-1-minuto)
5. [Uso](#uso)
6. [Comunicacao Entre Agentes](#comunicacao-entre-agentes)
7. [Padroes de Time](#padroes-de-time)
8. [Customizacao](#customizacao)
9. [FAQ](#faq)
10. [Arquitetura](#arquitetura)

---

## O Problema

Voce esta no meio de uma tarefa complexa com Claude Code. Talvez precise:

- Refatorar um modulo **enquanto** outro agente escreve testes para o comportamento antigo
- Ter um revisor de seguranca escaneando o codebase **enquanto** voce implementa features
- Rodar tres agentes com hipoteses concorrentes sobre um bug, em paralelo
- Dividir uma feature grande entre multiplos agentes para terminar mais rapido

Rodar multiplos terminais manualmente e caos. Dois agentes editam o mesmo arquivo — conflito de merge. Ninguem sabe o que o outro esta fazendo. Voce gasta mais tempo coordenando do que codando.

As alternativas nao sao otimas:

| Abordagem | Problema |
|-----------|----------|
| Multiplos terminais manualmente | Conflitos de arquivo, sem coordenacao, caos |
| Agent Teams (experimental) | Requer flag experimental, controle limitado |
| Frameworks Python de orquestracao | Setup pesado, dependencias, over-engineered |
| Agente unico, trabalho sequencial | Lento — voce esta desperdicando paralelismo |

---

## A Solucao

**`orchestra.sh`** — um unico shell script (~400 linhas) que:

- Cria uma **sessao tmux** com um painel por agente (grid lado a lado)
- Da a cada agente seu proprio **git worktree** (filesystem isolado — zero conflitos de merge)
- Configura um diretorio compartilhado **`.orchestra/`** para comunicacao entre agentes
- Fornece um **painel de dashboard** com atualizacao ao vivo dos status
- Limpa **tudo** (sessao tmux, worktrees, branches) quando voce terminar

Cada agente e uma instancia padrao de Claude Code com `--resume --name`. Sem forks, sem wrappers, sem hacks. So tmux + git worktrees + um protocolo de coordenacao.

```
  tmux session: orchestra
 ┌────────────────────────────────────────────────────────────────┐
 │                                                                │
 │  ┌──────────────┐  ┌──────────────┐  ┌──────────────────────┐ │
 │  │     lead     │  │   agent-1    │  │      dashboard       │ │
 │  │              │  │              │  │                      │ │
 │  │  claude      │  │  claude      │  │  ● lead: working     │ │
 │  │  --name lead │  │  --name      │  │  ● agent-1: working  │ │
 │  │              │  │    agent-1   │  │  ○ agent-2: idle     │ │
 │  ├──────────────┤  ├──────────────┤  │  ○ agent-3: idle     │ │
 │  │   agent-2    │  │   agent-3    │  │                      │ │
 │  │              │  │              │  │  messages: 2 unread   │ │
 │  │  claude      │  │  claude      │  │                      │ │
 │  │  --name      │  │  --name      │  │                      │ │
 │  │    agent-2   │  │    agent-3   │  │                      │ │
 │  └──────────────┘  └──────────────┘  └──────────────────────┘ │
 │                                                                │
 └────────────────────────────────────────────────────────────────┘
          │              │         reads / writes
          ▼              ▼              ▼
 ┌────────────────────────────────────────────────────────────────┐
 │  .orchestra/                                                   │
 │                                                                │
 │  ┌────────────┐ ┌──────────┐ ┌──────────┐ ┌────────────────┐ │
 │  │ COORD.md   │ │ task.md  │ │ status/  │ │  messages/     │ │
 │  │ agent rules│ │ task info│ │ statuses │ │ agent messages │ │
 │  └────────────┘ └──────────┘ └──────────┘ └────────────────┘ │
 │                                                                │
 └────────────────────────────────────────────────────────────────┘

       git worktrees · isolated branches · zero file conflicts
```

---

## Como Funciona

### Tres camadas de isolamento

**1. Git worktrees** — Cada agente recebe sua propria copia do repositorio via `git worktree`. Podem editar qualquer arquivo sem conflitar com outros agentes. Cada worktree esta na sua propria branch (`lead/working`, `agent-1/working`, etc.).

**2. Arquivos de status** — Cada agente mantem um diario em `.orchestra/status/<nome>.md` declarando no que esta trabalhando e quais arquivos reservou. Outros agentes leem esses arquivos antes de comecar.

**3. Protocolo de coordenacao** — Um `COORDINATION.md` e gerado automaticamente com regras que cada instancia de Claude Code segue: leia antes de comecar, declare seu trabalho, respeite locks de arquivo, verifique mensagens.

### O que acontece quando voce roda `start`

```
./orchestra.sh start -n 3 -t "Construir uma REST API"
```

1. Cria o diretorio `.orchestra/` com arquivos de status, descricao da tarefa e regras de coordenacao
2. Cria git worktrees em `.worktrees/` — um por agente, cada um na sua branch
3. Copia o diretorio de coordenacao para cada worktree
4. Cria uma sessao tmux com grid lado a lado (agentes + dashboard)
5. Lanca `claude --resume --name <agente>` em cada painel
6. Inicia um loop `watch` no painel de dashboard mostrando status ao vivo
7. Anexa voce a sessao tmux

### O que acontece quando voce roda `stop`

```
./orchestra.sh stop
```

1. Encerra a sessao tmux (todas as instancias de Claude Code terminam graciosamente)
2. Remove todos os git worktrees em `.worktrees/`
3. Limpa referencias de worktrees obsoletas no git

Use `--keep-worktrees` para preservar os worktrees para inspecao posterior.

### O que acontece quando voce roda `collect`

```
./orchestra.sh collect
```

1. Encontra todas as branches dos agentes (`*/working`, `*/feat-*`, `*/fix-*`, `*/refactor-*`)
2. Conta commits em cada branch relativo a main
3. Faz merge de cada branch na main com `--no-ff` (preservando historico)
4. Reporta conflitos para resolucao manual

Use `--dry-run` para previa sem fazer merge.

---

## Setup (1 minuto)

### Pre-requisitos

- **tmux** — `brew install tmux` (macOS) ou `apt install tmux` (Linux)
- **git** — voce ja tem
- **Claude Code CLI** — instalado e autenticado (`claude` no seu PATH)

### Instalar

```bash
# Opcao A: Baixar direto no seu projeto
curl -o orchestra.sh https://raw.githubusercontent.com/lucasrosati/claude-maestro/main/orchestra.sh
chmod +x orchestra.sh

# Opcao B: Clonar e copiar
git clone https://github.com/lucasrosati/claude-maestro.git /tmp/claude-maestro
cp /tmp/claude-maestro/orchestra.sh ./
chmod +x orchestra.sh

# Opcao C: Instalacao global (disponivel em qualquer lugar)
curl -o ~/.local/bin/orchestra https://raw.githubusercontent.com/lucasrosati/claude-maestro/main/orchestra.sh
chmod +x ~/.local/bin/orchestra
```

### Primeira execucao

```bash
cd seu-projeto/
./orchestra.sh start
```

Pronto. Quatro agentes Claude Code em um grid tmux, cada um com seu worktree.

---

## Uso

### Iniciar um time

```bash
# Padrao: 4 agentes
./orchestra.sh start

# Quantidade customizada
./orchestra.sh start -n 2

# Com descricao de tarefa compartilhada
./orchestra.sh start -n 3 -t "Refatorar o modulo de auth em servicos separados"

# Com papeis especificos e prompts iniciais
./orchestra.sh start \
  --lead "Voce e o arquiteto. Projete a estrutura da API primeiro." \
  --agent "Voce cuida da implementacao backend. Aguarde o design do arquiteto." \
  --agent "Voce escreve testes. Acompanhe o progresso do implementador."

# Sem worktrees (filesystem compartilhado)
./orchestra.sh start --no-worktrees

# Sem painel de dashboard
./orchestra.sh start --no-dashboard

# Com modelo especifico
./orchestra.sh start --model sonnet
```

### Enviar mensagens

```bash
# Mensagem para um agente especifico
./orchestra.sh msg agent-1 "Use JWT para auth, nao sessions"

# Broadcast para todos os agentes
./orchestra.sh broadcast "Pausem e commitem o trabalho atual antes de continuar"
```

### Monitorar status

```bash
./orchestra.sh status
```

### Coletar e fazer merge

```bash
# Preview do que seria mergeado
./orchestra.sh collect --dry-run

# Merge de todas as branches na main
./orchestra.sh collect
```

### Encerrar

```bash
# Parar tudo e limpar
./orchestra.sh stop

# Parar mas manter worktrees
./orchestra.sh stop --keep-worktrees
```

---

## Comunicacao Entre Agentes

Agentes se comunicam pelo filesystem — sem IPC, sem sockets, sem chamadas de rede. Isso e deliberado: e simples, debugavel e funciona em qualquer ambiente.

### Arquivos de status (agente → mundo)

Cada agente mantem `.orchestra/status/<nome>.md`:

```markdown
# agent-1 — Diario de sessao

Status: working
Task: Implementando endpoints CRUD de usuario
Branch: agent-1/working
Files: src/routes/users.ts, src/models/user.ts
Started: 2026-04-15 14:30
Notes: Preciso de src/middleware/auth.ts depois que lead terminar
```

O campo **Files** funciona como mutex. Se `lead` reservou `src/middleware/auth.ts`, outros agentes sabem que nao devem editar. Quando `lead` termina e remove da lista, esta livre.

### Mensagens (usuario/agente → agente)

Mensagens ponto-a-ponto vao para `.orchestra/messages/`:

```bash
./orchestra.sh msg agent-1 "Mude para Zod ao inves de Joi"
```

Broadcasts vao para todos:

```bash
./orchestra.sh broadcast "Todos commitem — merge em 5 minutos"
```

### Protocolo de coordenacao

O `COORDINATION.md` gerado automaticamente instrui cada agente a:

1. **Ler todos os arquivos de status** antes de comecar qualquer tarefa
2. **Declarar trabalho** atualizando seu proprio arquivo de status
3. **Respeitar locks de arquivo** — nunca editar um arquivo que outro agente reservou
4. **Verificar mensagens** periodicamente
5. **Atualizar status** para "done" quando terminar
6. **Ficar na sua branch** — nunca commitar na main

---

## Padroes de Time

### Feature Team

Um arquiteto, N implementadores, um testador.

```bash
./orchestra.sh start \
  --lead "Projete o sistema de auth: modelo de dados, rotas, middleware" \
  --agent "Implemente os endpoints da API. Aguarde o design do lead" \
  --agent "Escreva testes de integracao para cada endpoint"
```

### Review Team

Multiplos revisores analisando o codebase de angulos diferentes.

```bash
./orchestra.sh start --no-worktrees \
  --agent "Revisao de seguranca: verifique OWASP Top 10" \
  --agent "Revisao de performance: N+1 queries, indexes, memory leaks" \
  --agent "Cobertura de testes: identifique caminhos criticos sem teste"
```

### Debug Team

Hipoteses concorrentes. Cada agente investiga uma teoria diferente.

```bash
./orchestra.sh start --no-worktrees -t "Usuarios reportam erro 500 no /api/checkout" \
  --agent "Hipotese: race condition na verificacao de estoque" \
  --agent "Hipotese: timeout do gateway de pagamento" \
  --agent "Hipotese: corrupcao de dados. Verificar migracoes recentes"
```

---

## Customizacao

### Numero de agentes

```bash
./orchestra.sh start --agents 2    # so 2
./orchestra.sh start --agents 6    # escalar
```

### Nomes customizados

```bash
./orchestra.sh start --name frontend --name backend --name devops
```

### Agentes customizados

Se voce tem [agentes customizados](https://docs.anthropic.com/en/docs/claude-code/agents) em `.claude/agents/`:

```bash
./orchestra.sh start \
  --agent "Rode o agente red-team-scanner neste codebase" \
  --agent "Rode o agente blue-team-defender apos o scanner terminar"
```

### Selecao de modelo

```bash
./orchestra.sh start --model opus       # capacidade maxima
./orchestra.sh start --model sonnet     # equilibrado (padrao)
./orchestra.sh start --model haiku      # rapido e barato
```

---

## FAQ

**Preciso de algum setup especial?**
Nao. So tmux, git e Claude Code CLI. Sem Python, Docker ou flags experimentais.

**Como os agentes sabem uns dos outros?**
Pelo diretorio `.orchestra/`. O `COORDINATION.md` gerado automaticamente diz a cada agente para ler os arquivos de status e verificar mensagens.

**O que impede dois agentes de editar o mesmo arquivo?**
Git worktrees dao a cada agente sua propria copia do repo, entao edits nunca conflitam fisicamente. Alem disso, o protocolo de status deixa agentes declararem quais arquivos estao usando, criando um lock cooperativo.

**Quanto custa?**
Cada agente e uma sessao separada de Claude Code. Use menos agentes ou `--model haiku` para economizar.

**Funciona no Linux?**
Sim. O script usa comandos POSIX-compativeis.

**E no Windows?**
Use WSL. Instale tmux e git dentro do WSL.

### Referencia rapida tmux

| Acao | Atalho |
|------|--------|
| Alternar entre paineis | `Ctrl-b` + setas |
| Zoom em um painel | `Ctrl-b` + `z` |
| Scroll para cima | `Ctrl-b` + `[` (setas, `q` para sair) |
| Desanexar da sessao | `Ctrl-b` + `d` |
| Reanexar depois | `tmux attach -t orchestra` |

---

## Arquitetura

```
seu-projeto/
├── orchestra.sh                  # O script (so isso voce precisa)
│
├── .orchestra/                   # Criado pelo `start`, hub de coordenacao
│   ├── COORDINATION.md           #   Regras para agentes (auto-gerado)
│   ├── task.md                   #   Descricao da tarefa (opcional)
│   ├── status/                   #   Arquivos de status dos agentes
│   │   ├── lead.md
│   │   ├── agent-1.md
│   │   ├── agent-2.md
│   │   └── agent-3.md
│   └── messages/                 #   Mensagens entre agentes
│       ├── ...-to-agent-1.md
│       └── ...-broadcast.md
│
└── .worktrees/                   # Criado pelo `start`, git worktrees
    ├── lead/                     #   Copia completa do repo para lead
    ├── agent-1/
    ├── agent-2/
    └── agent-3/

Branches git (criadas automaticamente):
  main
  ├── lead/working
  ├── agent-1/working
  ├── agent-2/working
  └── agent-3/working
```

---

## Links

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) — Agente de codigo da Anthropic
- [Claude Code Agents](https://docs.anthropic.com/en/docs/claude-code/agents) — Documentacao de agentes customizados
- [Git Worktrees](https://git-scm.com/docs/git-worktree) — Copias de trabalho isoladas
- [tmux](https://github.com/tmux/tmux/wiki) — Multiplexador de terminal

---

**Se isso te ajudou a entregar mais rapido com agentes paralelos, de uma estrela no repo e compartilhe com outros devs usando Claude Code.**
