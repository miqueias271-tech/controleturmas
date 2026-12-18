# 05 — Checklist de lançamento · Controle de Turmas e Professores

_Documento vivo — escrito a partir do código real em 13/12/2026 (guia "Os 5 documentos
antes do código"). Reler e conferir a cada recurso novo, antes de lançar.
Nenhum segredo real consta aqui: o repositório é público._

Conferido no código em 13/12/2026. `[x]` feito · `[ ]` falta · `[!]` atenção.
Repetir a cada recurso novo, antes de publicar — nas duas versões
(nuvem e Muse) quando a mudança for de interface/regra.

## Segurança (doc 01)
- [x] Senhas só com hash do Supabase Auth — camada de nuvem
- [x] Nenhum segredo no repo; build aborta se `service_role` aparecer — `build_cloud.py`
- [x] Cabeçalhos de segurança publicados e conferidos ao vivo — `_headers`
- [x] Escape de HTML, inclusive backup importado — fonte standalone
- [x] supabase-js de CDN com versão fixa + SRI — `build_cloud.py` (feito, conferido 18/12/2026)
- [!] Schema versionado consolidado (guard + A1/A2) — `supabase-schema.sql`
- [ ] Limite de tamanho de `app_data` — banco
- [!] Exclusão de conta sem deixar `app_data` órfão — banco/admin

## Autenticação (doc 02)
- [x] Confirmação de e-mail ligada — Supabase Auth (painel)
- [x] Conta nova pendente; aprovação e fechamento no servidor — trigger
- [x] Bloqueio corta API; admin bloqueado não é admin — políticas RLS
- [x] Admin vê só metadados, nunca conteúdo — políticas RLS
- [x] Timeout de inatividade 30 min padrão — camada de nuvem
- [!] Mensagens sem enumeração de e-mail — camada de nuvem
- [ ] Sair de todos os aparelhos / revogar sessões — camada de nuvem
- [ ] Senha mínima 8+ — painel Supabase Auth

## Dados e LGPD (doc 03)
- [x] Consentimento LGPD com timestamp do servidor — trigger
- [x] Política de Privacidade no app — camada de nuvem
- [x] Exportação JSON completa pelo usuário — Conta e backup
- [x] Coleta mínima, sem analytics — fonte standalone
- [!] Limpar dados locais ao sair (PC compartilhado) — fonte standalone

## Operação
- [x] HTTPS em tudo — conferido ao vivo
- [x] Deploy automático com histórico/rollback — GitHub → Cloudflare
- [x] PWA network-first — `sw.js`
- [!] Backup automático do banco: plano gratuito não tem — criar rotina
  de exportação periódica (o backup JSON do usuário não substitui)
- [ ] Alerta de erros/queda — processo
- [x] Nenhuma variável secreta no front-end — `build_cloud.py`
- [!] Plano de vazamento formalizado (rotacionar, bloquear, avisar,
  registrar) — falta passo a passo curto
- [ ] Domínio próprio (controleturmas.com.br) só após testes — decisão registrada

## Fase 1 do setor (I.O.)
- [ ] Rodar `supabase-setor-io-fase1.sql` no SQL Editor e conferir "Success".
- [ ] Simular RLS com dois professores e confirmar isolamento.
- [x] Cliente publicado com degradação amigável se o SQL ainda não rodou.
- [ ] Nomear o primeiro I.O. e testar com conta de professor real.

## Instituição → Setores → Professores
- [ ] Rodar `docs/supabase-instituicoes-setores.sql` no SQL Editor e
  conferir "Success. No rows returned".
- [ ] Conferir migração: instituição/setor criados e delegações antigas
  dentro de Energia e Automação.
- [ ] Testar conflito entre setores com professor em dois setores (delegação
  sobreposta deve ser impedida, sem detalhe do outro setor).
- [x] Cliente publicado com degradação amigável (modo legado) se o SQL
  ainda não rodou.

## Contrato do professor e jornada
- [ ] Rodar `docs/supabase-jornada-contrato.sql` no SQL Editor e conferir
  "Success. No rows returned".
- [ ] Testar interjornada: aula até 22h30 e delegação às 7h do dia
  seguinte deve ser impedida, indicando 9h30.
- [ ] Testar Marcar dias em lote com um dia em conflito (deve pular com
  motivo) e troca de professor de U.C. com impedimento.
- [x] Cliente publicado com degradação se o SQL ainda não rodou (sem
  botão de contrato; conferência anterior mantida).
- [x] Rollback registrado: commit d19d3ef (cliente anterior) em
  `workspace/cloud-build/rollback-d19d3ef/`.

## Planos de Curso / Painel TV / mini calendário (17/12/2026)
- [x] Rodar `docs/supabase-plano-de-curso.sql` e conferir os dois planos
  semeados (Eletrotécnica 2022.0, Eletromecânica 2023.0).
- [ ] Criar turma a partir de um plano, dividir uma U.C. entre dois
  professores e conferir a soma das horas (teste do Seik pendente).
- [x] Painel TV em nova guia com sessão viva, só Dia, turno pelo relógio.
- [ ] Testar Painel TV em tela cheia na TV/computador do setor.
- [x] Relatório e Cronograma PDF abrindo em nova guia (Imprimir/Fechar).
- [ ] Testar mini calendário logado (marcar dias, feriados, impedidos).
- [x] Seeds de teste fictícios carregados para escala — **zerar tudo**
  antes do uso real.

## Lote das habilidades (18/12/2026)
- [x] supabase-js com versão fixa + SRI — `build_cloud.py`
- [x] CSV sem injeção de fórmula (`secCsvQ`/`q`) — camada de nuvem
- [x] Logout zera dados do setor/contas em memória e para timers da TV
- [x] Contraste do tema escuro por tokens, foco âmbar na sidebar,
  números tabulares, alvos I.O. de 40px, placeholders genéricos
- [x] Toast `role=status`, regiões roláveis focáveis (Mapa/Professores/
  Turmas/Planos), foco inicial no Cancelar em confirmação destrutiva
- [x] Aba Recolher na divisão da sidebar; Guia de uso no menu lateral
- [ ] Rodar `docs/supabase-endurecimento-io.sql` no SQL Editor (ler
  riscos/testes no arquivo; conferir duplicados de Evento antes) e
  simular: desvinculado não lê, bloqueado não lê, segundo professor lê,
  I.O. não troca e-mail/user_id, Evento duplicado recusado.
