# 01 — Segurança · Controle de Turmas e Professores

_Documento vivo — escrito a partir do código real em 13/12/2026 (guia "Os 5 documentos
antes do código"). Reler e conferir a cada recurso novo, antes de lançar.
Nenhum segredo real consta aqui: o repositório é público._

Sistema: https://controleturmas.pages.dev/ · Código: arquivo único gerado a
partir da fonte standalone + camada de nuvem (`build_cloud.py`) · Banco/auth:
Supabase (projeto compartilhado com a Agenda de Laboratórios, região São
Paulo) · Publicação: GitHub → Cloudflare Pages · PWA instalável. Existe
também a versão dentro do Muse (sem login público, dados na conta Muse).

## Senhas

- Senhas **nunca** são guardadas pelo nosso código: Supabase Auth, com hash
  gerenciado por ele. Nada de senha em texto puro em banco, código ou log.
- Troca de senha exige a senha atual (reautenticação).
- Mínimo atual: 6 caracteres. **[!] Subir para 8+** no painel Auth
  (prioridade baixa).

## Chaves e segredos

| Chave | Onde fica | Observação |
|---|---|---|
| `anon key` do Supabase | Embutida no HTML publicado | **Pública por desenho**; quem protege é o RLS. O build aborta se `service_role` aparecer no HTML. |
| `service_role` | **Em nenhum lugar do código/Git** | Nunca revelada nem usada. |
| Senha do banco | Só com o administrador | Nunca registrada. |
| Tokens de sessão | `localStorage` do aparelho | Ver 04-mapa-de-ameacas. |

**Plano se vazar:** `anon` não exige ação. `service_role`/senha do banco:
rotacionar no painel do Supabase imediatamente, revisar contas/sessões e
republicar.

## Dados sensíveis e quem lê no banco

- Cada conta tem **uma linha** em `app_data` com o JSON completo do seu
  controle (professores, turmas, U.C.s, aulas, ciclo, planejamento/eventos).
- RLS: **só o dono, e só com conta ativa**, lê/escreve o próprio JSON.
  **O admin não lê o conteúdo de ninguém** — só metadados de `profiles`
  (nome, e-mail, papel, status, datas), como projetado.
- Em trânsito HTTPS; em repouso, criptografia do provedor.

## Cabeçalhos e superfície web (conferido ao vivo em 13/12/2026)

`_headers`: `X-Frame-Options: DENY`, CSP (`frame-ancestors 'none';
base-uri 'self'; object-src 'none'`), HSTS, `Permissions-Policy`,
`Referrer-Policy`, `nosniff`. Escape de HTML consistente (124 usos de
`esc()` na auditoria), inclusive ao importar backup JSON.

## O que está certo / o que falta (por prioridade)

Certo: isolamento por dono no banco; aprovação/bloqueio no servidor (conta
nova `pending`, bloqueada sem API, admin bloqueado não é admin); trigger
anti-auto-promoção; backup JSON exportável pelo próprio usuário; nenhum
segredo no repo público.

Falta / atenção:
1. **[x] supabase-js de CDN** — versão fixa (2.120.0) + SRI no HTML
   publicado (conferido em 18/12/2026).
2. **[!] Schema versionado incompleto**: `supabase-schema.sql` não contém o
   trigger anti-escalação nem as correções A1/A2 — restaurar só ele reabre
   a auto-promoção a admin. Consolidar schema único idempotente.
   Prioridade média.
3. **[ ] `app_data` sem limite de tamanho** nem validação de esquema no
   servidor. Prioridade baixa.
4. **[!] Exclusão de conta pelo admin deixa `app_data` órfão** (RLS impede
   apagar dado alheio) — expurgo completo exige painel/SQL. Prioridade
   média (LGPD).
5. **[ ] Dados locais permanecem após sair** (snapshot/auto-backup em
   `localStorage`) — em PC compartilhado ficam no disco. Prioridade baixa.

## Atualização 17–18/12/2026 (Planos, Painel TV, exports, lote das habilidades)

- **SRI feito**: supabase-js fixado em versão exata (2.120.0) com
  `integrity` (sha384) e `crossorigin` no HTML publicado — o item 1 da
  lista acima está resolvido; CDN adulterada não executa.
- **Planos de Curso** (`docs/supabase-plano-de-curso.sql`, rodado):
  `course_plans`/`plan_modules`/`plan_ucs` com RLS só do I.O. do setor e
  do administrador; professor não lê a estrutura do plano. Turma nasce do
  plano com U.C.s prontas (carga adotada até +20%), U.C. pode ser dividida
  entre dois professores (`teacher2_id` + horas de cada um).
- **Painel TV**: abre em **nova guia** (`?painel-tv=1`) com a **sessão
  viva** da conta (sem link público, sem token na URL); mostra só o turno
  atual do setor da conta logada e fecha a guia pelo botão. Quem não tem
  sessão não vê nada além da tela de login.
- **Exports em nova guia**: relatório da Visão geral e Cronograma PDF da
  turma abrem em guia nova com Imprimir/Fechar, gerados no navegador a
  partir dos dados já visíveis ao I.O./admin — nenhum dado novo sai do
  cliente além do que a RLS já entregou.
- **Mini calendário de agendamento**: seleção de dias conferida no
  servidor a cada dia (conflito/jornada); dia impedido não entra.
- **CSV sem injeção de fórmula** (18/12): células exportadas que começam
  com `=`, `+`, `-`, `@`, tab ou CR ganham apóstrofo na frente
  (`secCsvQ` e o `q` do fechamento), para a planilha não executar
  conteúdo vindo de nome de turma/professor.
- **Logout limpa a memória** (18/12): sair zera `sectorData` e a lista de
  contas em memória e para os timers do Painel TV. Snapshots locais do
  painel pessoal continuam no aparelho (item 5 acima segue aberto).
- **Seeds fictícios**: os dados de teste carregados no setor (professores,
  turmas com Evento, U.C.s e aulas geradas) são inventados para teste de
  escala e serão zerados antes do uso real; nenhum dado pessoal real foi
  semeado.
- **Endurecimento do I.O. preparado, aguardando execução**:
  `docs/supabase-endurecimento-io.sql` (18/12, idempotente/reversível)
  fecha leitura de conta não ativa/desvinculada, troca de
  `user_id`/e-mail de professor pelo I.O., incoerência entre setores,
  leitura do segundo professor e Evento duplicado no setor. **Ainda não
  rodado no banco** — até rodar, valem as políticas anteriores.
