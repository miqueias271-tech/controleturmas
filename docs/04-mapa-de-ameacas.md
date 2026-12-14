# 04 — Mapa de ameaças · Controle de Turmas e Professores

_Documento vivo — escrito a partir do código real em 13/12/2026 (guia "Os 5 documentos
antes do código"). Reler e conferir a cada recurso novo, antes de lançar.
Nenhum segredo real consta aqui: o repositório é público._

## Arquitetura

```
Navegador/PWA (HTML único, Cloudflare Pages, HTTPS)
   │  supabase-js (CDN jsDelivr) + anon key pública
   ▼
Supabase Auth + Postgres/PostgREST (RLS por dono, triggers)
GitHub (código público) → deploy automático no Cloudflare Pages
Versão Muse (artefato, dados na conta Muse, sem login público)
Backup JSON manual do usuário (arquivo dele)
```
Sem servidor próprio, sem pagamento, sem upload para servidor (importação
de backup é lida no navegador).

## Ameaças por parte

| Ameaça | Chance | Estrago | Como testar (teste) | Correção / estado |
|---|---|---|---|---|
| Ler dado de outra conta (IDOR) | Baixa | Turmas/aulas alheias expostas | Conta de teste consultar `app_data` de outro `user_id` | RLS dono+ativo; admin só metadados — conferido |
| Estranho cria conta e usa o sistema | Era média | Uso indevido, porta para a Agenda | Cadastro novo tentar entrar | **Corrigido 13/12/2026**: nasce `pending` até aprovação |
| Bloqueado segue na API | Era média | Bloqueio inútil | Token de conta bloqueada de teste | **Corrigido 13/12/2026**: políticas exigem conta ativa |
| Auto-promoção a admin | Baixa | Tomada do sistema | Update do próprio `role` | Trigger congela; **[!]** fora do schema versionado — consolidar |
| Força bruta | Média | Conta invadida | — (não em produção) | Rate limit Supabase; **[ ]** senha 8+ |
| XSS via nome de turma/professor ou backup importado | Baixa | Sessão roubada | Backup de teste com HTML nos campos | Escape consistente; **[ ]** CSP completa |
| Clickjacking | Baixa | Cliques induzidos (ex.: aprovar conta) | Iframe de teste | **Corrigido**: DENY + `frame-ancestors 'none'` |
| CDN comprometida | Baixa | JS malicioso = contas tomadas | — | **[ ]** Versão fixa + SRI ou servir do repo |
| JSON gigante em `app_data` | Baixa | Custo/armazenamento | Conta de teste gravar MBs | **[ ]** Check de tamanho no banco |
| Dados locais após logout em PC compartilhado | Média | Próximo usuário lê snapshot no disco | Sair e inspecionar `localStorage` | **[ ]** Limpar ao sair (opção ou padrão) |
| Exclusão incompleta (órfão) | Média | Dado pessoal retido após pedido | Excluir conta de teste e conferir tabelas | **[!]** Função de exclusão admin ou rotina de expurgo |
| Perda de dados (sem backup do banco) | Média | Contas sem recuperação | — | **[!]** Exportação periódica do banco; usuário tem backup JSON próprio |

Simulações só com contas de teste, nunca em produção nem contra terceiros.

## Ameaças novas consideradas (setor/I.O.)
- Professor tentando ler a regência de outro: bloqueado por RLS
  (teste de simulação documentado no SQL da fase 1).
- Professor tentando escrever/delegar: sem política de escrita para ele.
- I.O. tentando virar admin ou nomear outro I.O.: gatilho de colunas
  privilegiadas congela `role` para não-admin.
- Vínculo roubado por e-mail alheio: `claim_sector_teacher()` usa o e-mail
  da sessão autenticada no servidor, nunca um valor enviado pelo cliente.
- Conta pendente/bloqueada acessando o setor: políticas exigem papel ativo
  (io/admin) ou vínculo da própria conta ativa.

## Ameaças novas consideradas (instituições/setores)
- I.O. de um setor lendo/delegando em outro: RLS por `sector_id`
  (`is_sector_io()`), sem acesso cruzado.
- Professor delegado em dois setores no mesmo horário: gatilho
  `sector_lessons_conflict_guard` impede a delegação sobreposta em qualquer
  setor (com trava consultiva contra envios simultâneos) e a mensagem não
  revela detalhes do outro setor. Trocar o professor de uma U.C. passa pela
  mesma conferência (`sector_ucs_teacher_guard`).
- I.O. nomeando outro I.O. ou vinculando conta não aprovada: nomeação é só
  do admin (`set_sector_io()`); vínculo exige conta ativa e gestão do setor.
- Vazamento de carga de outro setor: `teacher_day_hours()` devolve só o
  total de horas do dia (alerta de 10h), nenhum detalhe.
