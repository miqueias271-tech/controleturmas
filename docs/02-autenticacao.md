# 02 — Autenticação · Controle de Turmas e Professores

_Documento vivo — escrito a partir do código real em 13/12/2026 (guia "Os 5 documentos
antes do código"). Reler e conferir a cada recurso novo, antes de lançar.
Nenhum segredo real consta aqui: o repositório é público._

## Quem acessa e como loga

- Cada professor/coordenador com a própria conta (e-mail + senha, Supabase
  Auth, **confirmação de e-mail**). Mesmas contas da Agenda de Laboratórios.
- Cadastro com aceite da Política de Privacidade (LGPD), consentimento com
  **timestamp do servidor**.
- **Conta nova nasce `pending`** e não acessa dados até o admin aprovar
  (Administração geral → Aprovar) — imposto no banco. Fechar cadastros no
  painel também vale no servidor.
- Conta bloqueada perde acesso à API; admin bloqueado deixa de ser admin.
  Contas bloqueadas são excluídas após 30 dias (rotina no painel admin).

## Sessão

- Timeout por inatividade **30 minutos** por padrão, ajustável por aparelho
  em Configurações → Privacidade e sessão (inclui opção "Nunca").
- **[!] Timeout é timer no cliente**; token em `localStorage` segue válido
  no servidor até expirar.
- **[ ] "Sair de todos os aparelhos"** não existe; trocar senha não revoga
  outras sessões automaticamente.

## Papéis — o que cada um vê e faz

| Papel | Vê | Faz |
|---|---|---|
| Usuário (`user`) | Só os próprios dados (turmas, professores, aulas, ciclo, relatórios) | Tudo dentro da própria conta; backup/importação JSON; configurações |
| Supervisor (`supervisor`) | Na Agenda: gestão de labs/bloqueios. Aqui: igual a usuário | Papel existe por causa da Agenda; sem poder extra neste sistema |
| Administrador (`admin`) | Idem + Administração geral (**só metadados** das contas) | Aprovar/bloquear/excluir contas, papéis, abrir/fechar cadastros, exigir aprovação. **Não lê turmas/aulas de ninguém** |
| Pendente/bloqueado | Tela de aviso | Nada, nem pela API |

Todas as telas (Dashboard, Agenda, Turmas, Professores, U.C.s, Ciclo,
Conflitos, Configurações, Conta e backup, Administração) ficam atrás do
login; autorização real está no RLS. Auto-promoção bloqueada por trigger
que congela papel/status/e-mail para não-admins.

## Recuperação e tentativas repetidas

- Recuperação por link de e-mail para a própria origem.
- **[!] Mensagens que confirmam e-mail cadastrado** (cadastro/recuperação)
  permitem enumeração — tornar genéricas.
- Força bruta: rate limit do Supabase Auth. **[ ]** Captcha/Turnstile só se
  houver abuso.

## Gestão de setor (I.O.) — fase 1 (2026-12-14)
- Novo papel `io` (Instrutor Orientador), nomeado somente pelo administrador
  geral em Administração geral → "Tornar I.O." (e removível ali). O I.O. não
  altera papéis: o gatilho de colunas privilegiadas continua valendo.
- Professor vinculado vê em "Minha regência" somente o delegado a ele,
  somente leitura. Vínculo automático pelo e-mail da conta via função
  `claim_sector_teacher()` (sem parâmetro do cliente; só vincula o próprio
  e-mail autenticado, se o vínculo estiver sem dono).

## Gestão de setor (I.O.) — fase 2 (2026-12-14)
- Dashboard "Visão geral do setor" (indicadores, carga por professor no ciclo
  21→20, conflitos do setor, próximas aulas e exportação CSV do fechamento)
  visível somente para `io` e para o administrador geral, que usa a área do
  setor exatamente como um I.O. — sem nenhum selo ou rótulo adicional na
  interface. Nenhuma regra de segurança mudou: a leitura continua filtrada
  pela RLS das tabelas `sector_*` e o professor não tem acesso a essa tela
  nem aos dados de outros professores.

## Instituição → Setores → Professores (2026-12-14)
- Novas tabelas `institutions`, `sectors` e `sector_members` (vínculo
  conta/professor ↔ setor, papel `io` ou `teacher` por setor). Um professor
  pode estar em vários setores; o I.O. é nomeado por setor, só pelo
  administrador geral (`set_sector_io()`), que também mantém `profiles.role`
  em sincronia. O administrador gerencia todas as instituições/setores sem
  selo adicional na interface.
- Vínculo sem convite: I.O./admin escolhe uma conta já aprovada
  (`list_linkable_accounts()` devolve só nome/e-mail de contas ativas, e só
  para I.O./admin) e vincula com `link_account_to_sector()`, que confere no
  servidor se quem chama gerencia aquele setor. Vínculos antigos por e-mail
  (`claim_sector_teacher()`) continuam valendo.
- RLS por setor: I.O. só lê/escreve o(s) setor(es) dele e só vincula/
  desvincula professores (não nomeia I.O.); professor lê somente o delegado
  a ele em cada setor.

## Contrato do professor e jornada (2026-12-14)
- O contrato fica em colunas de `sector_teachers` (carga semanal/mensal,
  limite de horas/dia, interjornada, intrajornada e modo bloquear/avisar
  por regra). Só o I.O. do setor do professor (ou o admin) edita: a
  política de escrita de `sector_teachers` foi dividida em
  insert/update/delete, com update/delete restritos a quem gerencia um
  setor do professor.
- A conferência de jornada é no servidor (`teacher_lesson_issues()` +
  gatilhos de aula e de troca de professor da U.C.), somando todos os
  setores: sobreposição sempre bloqueia; interjornada/limite do dia/
  intrajornada bloqueiam ou avisam conforme o contrato. A RPC
  `teacher_lesson_check()` (só I.O./admin) devolve apenas mensagens
  genéricas para a tela, sem detalhe de outro setor.
- Reversível: SQL aditivo; o cliente degrada sem ele e o rollback do
  cliente é o commit d19d3ef.

## Modos de visão (2026-12-14)
- Navegação separada por modo, só com os modos que a conta tem (seletor no
  topo do menu; usuário comum não vê seletor; modo lembrado por aparelho):
  **Administrador** (contas e acesso, instituições e setores), **I.O.**
  (painel do gestor do setor) e **Usuário** (painel pessoal + Minha
  regência somente leitura). Admin alterna entre os três; I.O. entre I.O.
  e Usuário. É reorganização de interface: nenhuma regra de servidor
  (RLS, jornada, conflito entre setores) mudou.
- Nomear I.O. e vincular professor acontecem na conta da pessoa, em
  Contas e acesso (modo Administrador): "Tornar I.O. de um setor" e
  "Vincular a um setor como professor", escolhendo instituição/setor na
  janela — usando `set_sector_io()` e `link_account_to_sector()`, que
  conferem permissão no servidor.

## Modo I.O. em páginas próprias (2026-12-14)
- O modo I.O. saiu da página única com abas e virou páginas separadas na
  sidebar, como o restante do site: **Visão geral do setor** (indicadores,
  carga × contrato, conflitos/atenções de jornada, próximas aulas,
  exportar fechamento), **Turmas** (criar/editar/excluir turmas do setor;
  abrir uma turma mostra suas U.C.s), **Unidades Curriculares** (criar/editar
  U.C. de cada turma, dias que faltam, Marcar dias, delegar aula avulsa,
  trocar professor) e **Professores** (definir quais professores cadastrados
  são do setor, setor de atuação e contrato). O seletor de setor no topo da
  página vale para todas. No celular, as quatro páginas ficam na barra
  inferior e no menu Mais.
- Papéis reforçados na interface: quem cria setores e define quem é I.O. é
  só o modo Administrador. O cartão "I.O. deste setor" saiu do painel do
  I.O. (inclusive para o administrador em modo I.O.); nomear e remover I.O.
  acontecem em Contas e acesso ("Tornar I.O. de um setor" / "Remover I.O.
  de um setor"). No servidor, `set_sector_io()` continua só-admin e a
  política `sector_members_write` só deixa o I.O. escrever vínculos de
  professor (`member_role = 'teacher'`): ele não se autodeclara I.O., não
  se autoremove e não altera o próprio `member_role`. Na página
  Professores, vínculo de I.O. não mostra botão de desvincular.
- Reorganização de interface: nenhuma regra de servidor (RLS, jornada,
  conflito entre setores) mudou; nenhum SQL novo.

## Mapa da Regência (2026-12-15)
- Página padrão do modo I.O. (abre nele ao entrar no modo), antes da
  Visão geral: grade dias × professores do setor agrupados por turno
  (Matutino/Vespertino/Noturno), cores por tipo, legenda, navegação de
  mês/semana/ciclo 21→20, filtros por turno/professor/turma e busca.
  Clicar numa célula delega ou edita/exclui a delegação daquele
  dia/turno/professor, com as conferências existentes.
- Tipo de atividade (`docs/supabase-mapa-regencia.sql`, aditivo):
  `sector_lessons.activity_type` ('aula' padrão | 'planejamento' |
  'outra'), `teacher_id` e `activity_label`; planejamento/outras podem
  existir sem U.C., contam na jornada e nos indicadores do contrato
  (% em sala / planejamento / outras, h/dia, média semanal, % útil,
  meta), mas não como carga de U.C. nem bloqueiam a turma.
- Servidor: `teacher_lesson_issues()`, guard de conflito e
  `teacher_day_hours()` somam atividades sem U.C.
  (`coalesce(l.teacher_id, u.teacher_id)`); RLS de leitura do professor
  inclui atividades delegadas direto para ele. Sem o SQL, o cliente
  degrada: mapa mostra/delega aulas e avisa que planejamento/outras
  aguardam a ativação. Rollback do cliente: commit a525961.

## Cadastro ampliado: RPA e turmas (2026-12-15)
- `docs/supabase-cadastro-rpa-turmas.sql` (aditivo): `sector_teachers`
  ganha `bond_type` ('quadro' padrão | 'rpa') e o registro do contrato
  RPA (tipo, horas contratadas, valor pago, início/término);
  `sector_classes` ganha `course_type` (tecnico | fic | nem_tecnico) e
  anos/meses de início e término. Situação da turma (ativa/finalizada/
  futura) e carência RPA são calculadas no cliente, sem trava nova —
  regras de recontratação aguardam confirmação da empresa.
- Sem o SQL, o cliente degrada: todos aparecem como quadro e os campos
  novos ficam ocultos. RLS inalterada.

## Evento da turma (2026-12-15)
- `docs/supabase-evento-turma.sql` (aditivo): `sector_classes` ganha
  `evento` (texto curto, número do Evento da turma na instituição).
  RLS inalterada; sem o SQL, o campo aparece desativado com aviso.
- A visão de conflitos/atenções (card do Mapa e da Visão geral) é só
  leitura calculada no cliente sobre dados já visíveis ao I.O./admin;
  os botões de correção reusam os fluxos existentes com as mesmas
  conferências do servidor.

## Planos de Curso, Painel TV e mini calendário (2026-12-17)

- **Planos de Curso** no modo I.O.: plano é registro do setor (módulos →
  U.C.s com carga/objetivo); turma criada do plano já nasce com as U.C.s,
  carga adotada até +20% sobre o plano, professor por U.C. inclusive
  **dividida entre dois professores** com horas somando a carga. U.C.
  avulsa (curso sem plano) continua existindo. Nova versão do plano é
  rascunho e não reescreve turmas já criadas. RLS: só I.O. do setor/admin
  leem e escrevem planos.
- **Painel TV** (modo I.O., só Dia): abre em nova guia com a sessão viva
  da conta, cores SENAI com legenda de tipos, turno atual pelo relógio,
  rotação de páginas e relógio com segundos; botão fecha a guia. Sem
  login, a guia cai na tela de acesso — não existe link público do painel.
- **Mini calendário de agendamento** (Marcar dias na U.C.): professor
  (conta a parte de cada um em U.C. dividida), turno, calendário clicável
  entre meses com feriados/datas comemorativas e fins de semana
  diferenciados, desconto de horas ao vivo e finalização em lote com as
  conferências do servidor por dia.
- **Exports em nova guia**: relatório da Visão geral, Cronograma PDF por
  turma e Painel TV abrem em guia nova; a página de trabalho fica intacta.

## Sidebar e guia (2026-12-18)

- Recolher/expandir o menu virou **aba no meio da divisão** entre a
  sidebar e a área de trabalho (seta indica a direção, tooltip, teclado,
  `aria-expanded`); o botão do topo da sidebar saiu. No celular a aba não
  aparece (não há sidebar).
- O botão "?" do rodapé virou item **Guia de uso** no menu lateral, em
  todos os modos (Admin/I.O./Usuário), repetindo o tour guiado; no
  celular continua no menu Mais. Nenhuma regra de acesso mudou.
- Sair da conta agora também zera os dados do setor e das contas em
  memória e para os timers do Painel TV.
