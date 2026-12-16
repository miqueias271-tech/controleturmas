-- Controle de Turmas — Evento da turma do setor (15/12/2026)
-- Aditivo e idempotente: coluna nova em sector_classes com o número do
-- "Evento" da turma no sistema da instituição. Sem coluna nova de
-- permissão: a RLS existente de sector_classes já cobre leitura/escrita
-- (I.O./admin escrevem; professor só lê as turmas das suas U.C.s).
-- Antes de rodar, o cliente mostra o campo desativado com aviso.

alter table public.sector_classes
  add column if not exists evento text
    check (evento is null or char_length(trim(evento)) between 1 and 40);
