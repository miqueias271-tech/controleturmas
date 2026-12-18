# 03 — Proteção de dados · Controle de Turmas e Professores

_Documento vivo — escrito a partir do código real em 13/12/2026 (guia "Os 5 documentos
antes do código"). Reler e conferir a cada recurso novo, antes de lançar.
Nenhum segredo real consta aqui: o repositório é público._

Base legal: LGPD (Lei nº 13.709/2018). Sem clientes fora do Brasil
(GDPR/CCPA não se aplicam hoje). Hospedagem: Supabase, São Paulo (sa-east-1).

## Mapa dos dados, tabela por tabela

| Tabela | O que coleta | Para que serve | Quem acessa | Retenção / exclusão |
|---|---|---|---|---|
| `auth.users` (Supabase) | E-mail, senha (hash) | Login | O próprio; admin do projeto no painel | Até excluir a conta |
| `profiles` | Nome, e-mail, papel, status, consentimento, último acesso | Conta e administração | O próprio; admin vê metadados | Bloqueada excluída após 30 dias |
| `app_data` | JSON da conta: professores, turmas, U.C.s, aulas, ciclo, planejamento/eventos | O controle em si | **Só o dono ativo**; admin não lê | Enquanto a conta existir; **[!]** exclusão pelo admin deixa linha órfã (expurgo via painel) |
| `app_settings` | Cadastro aberto? Aprovação? | Configuração geral | Logados leem; admin altera | Permanente |

No aparelho: cache dos dados, snapshot por e-mail, auto-backup e
preferências em `localStorage`. **[!] Permanecem após sair** — em PC
compartilhado, considerar limpar no logout.

## Direitos do usuário

- **Exportar**: backup JSON completo em Conta e backup (portabilidade).
- **Corrigir**: direto no app (são os dados dele).
- **Excluir**: pedir pelo contato da Política de Privacidade; admin exclui
  a conta e confirma o expurgo do `app_data` no painel (ver ressalva acima).

## Coleta desnecessária

Nenhuma além do necessário: sem telefone/documento, sem analytics, sem
cookies de terceiros. Nomes de professores/turmas são dados que o próprio
usuário cadastra para trabalhar — responsabilidade compartilhada registrada
na Política de Privacidade.

## Tabelas do setor (fase 1)
`sector_classes`, `sector_teachers` (nome, e-mail, conta vinculada),
`sector_ucs` (turma, professor, carga horária) e `sector_lessons` (data,
horários, sala). RLS: I.O./admin ativos leem e escrevem tudo do setor;
professor lê somente linhas ligadas ao vínculo dele
(`sector_teachers.user_id = auth.uid()`); ninguém mais lê; professor não
escreve nada do setor. A gestão pessoal (`app_data`) segue isolada por dono,
sem relação com as tabelas do setor.

## Instituições e setores (2026-12-14)
`institutions`, `sectors` e `sector_members` guardam a estrutura
instituição → setores → professores e quem é I.O./professor em cada setor.
`sector_classes`/`sector_ucs`/`sector_lessons` ganharam `sector_id`.
Migração cria "Faculdade SENAI Roberto Mange" → "Energia e Automação" e
move tudo já delegado para esse setor. A lista de contas vinculáveis expõe
apenas nome e e-mail de contas ativas, somente a I.O./administrador.

## Contrato e jornada (2026-12-14)
`sector_teachers` ganhou os dados de contrato do professor (carga
contratada e parâmetros de jornada) e `sector_ucs` o bloco padrão da aula
(início, término, sala). São dados de gestão do setor: leitura e escrita
seguem a RLS existente (I.O. do setor/admin; professor lê só o dele).
Nenhum dado novo é exposto a outros professores; mensagens de impedimento
não revelam detalhes de outro setor.

## Valor pago ao RPA (2026-12-15)
`sector_teachers.rpa_amount` é dado financeiro do professor extraquadro.
Fica sob a mesma RLS do cadastro do setor (I.O. do setor e administrador
gerenciam; o professor lê só o próprio registro) e só sai do sistema nos
relatórios CSV gerados pelo próprio I.O./administrador.

## Evento da turma (2026-12-15)
`sector_classes.evento` guarda o número do Evento da turma, dado
administrativo do setor sob a mesma RLS das demais colunas da turma.

## Planos de Curso e divisão de U.C. (2026-12-17)

`course_plans`, `plan_modules` e `plan_ucs` guardam o itinerário do curso
(nome, tipo, versão, CBO, área/eixo, módulos, U.C.s com carga e objetivo)
— dado curricular do setor, sem dado pessoal. `sector_classes.plan_id`
liga a turma ao plano de origem; `sector_ucs` guarda a U.C. do plano, a
carga do plano × adotada e a divisão entre dois professores
(`teacher2_id`, `teacher_hours`, `teacher2_hours`). Leitura/escrita só do
I.O. do setor e do administrador; o professor lê a própria regência como
antes (a leitura do segundo professor entra com o SQL de endurecimento
de 18/12, ainda não rodado).

## Painel TV, exports e seeds de teste (2026-12-17/18)

- O Painel TV exibe, numa TV do setor, nome do professor, turma, sala e
  horário do turno atual — os mesmos dados da regência, na sessão logada
  do I.O./admin, sem link público. É exibição interna: quem posiciona a
  TV decide quem vê a tela.
- Relatório da Visão geral e Cronograma PDF são gerados no navegador e
  abertos em nova guia para imprimir; CSVs do setor agora neutralizam
  injeção de fórmula de planilha (18/12).
- Os seeds carregados para teste de escala (professores, turmas, U.C.s e
  aulas) são **fictícios** e serão zerados antes do uso real; placeholders
  de formulário não usam mais siglas de turmas reais (18/12).
