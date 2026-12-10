# Controle de Turmas e Professores — versão em nuvem

App de controle de turmas, professores, unidades curriculares (U.C.s), agenda,
planejamentos e ciclo 21→20, com **contas e dados na nuvem**: a conta criada no
computador funciona no celular, com confirmação de cadastro por e-mail e
recuperação de senha por e-mail.

- **Site:** Cloudflare Pages, publicado a partir deste repositório (`main`).
- **Contas e dados:** Supabase (Auth + Postgres), projeto `controleturmas`,
  região São Paulo (sa-east-1).
- **Instalável como app (PWA):** Android, iPhone e computador, pelo navegador.

## Como funciona

- **Cadastro aberto**, com confirmação por e-mail. Conta bloqueada fica
  guardada por 30 dias e depois pode ser excluída na tela de Administração.
- Cada conta só enxerga os próprios dados (RLS no banco). O administrador
  geral vê apenas nome, e-mail, situação e último acesso das contas — nunca o
  conteúdo das turmas, aulas ou U.C.s de ninguém.
- Os dados do app (professores, turmas, U.C.s, aulas, planejamentos, eventos
  e ciclos personalizados) ficam na tabela `app_data`, no mesmo formato do
  backup JSON do app — dá para importar um backup antigo na primeira entrada.
- A conta `miqueias271@gmail.com` é a administradora geral.

## Arquivos

| Arquivo | O quê |
|---|---|
| `index.html` | O app completo (uma só página). |
| `manifest.webmanifest`, `sw.js`, `icon-*.png`, `apple-touch-icon.png` | PWA: manifesto, service worker e ícones. |
| `_headers` | Cabeçalhos do Cloudflare Pages (Content-Type certo por arquivo). |

## Rodar localmente

```bash
python3 -m http.server 8000
# abrir http://localhost:8000
```

O app precisa de internet para carregar o cliente do Supabase (CDN) e falar
com o banco.

## Supabase (já configurado)

- Projeto: `controleturmas` — https://xgknjywakkktuzlpqyey.supabase.co
- Tabelas: `profiles`, `app_data`, `app_settings` (com RLS e triggers).
- Auth → Email: **Confirm email ligado**; redirect URL
  `https://controleturmas.pages.dev/**` cadastrada.
- A chave pública (`anon`) já está no `index.html` — ela é pública por
  desenho; a proteção vem do login + RLS. **Nunca** coloque neste repositório
  a chave secreta (`service_role`) nem a senha do banco.

## Publicação

O Cloudflare Pages publica este repositório automaticamente a cada push na
`main`. O domínio `controleturmas.com.br` só será apontado no fim, depois
que todos os testes passarem.
