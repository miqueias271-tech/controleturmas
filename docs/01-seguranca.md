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
1. **[ ] supabase-js de CDN sem versão fixa nem SRI** (`build_cloud.py`).
   Fixar + `integrity` ou servir do repo. Prioridade média.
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
