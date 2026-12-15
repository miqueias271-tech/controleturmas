-- Controle de Turmas e Professores — cadastro ampliado (15/12/2026)
-- Professores: vínculo quadro × RPA (extraquadro) e registro do contrato RPA.
-- Turmas: tipo de curso e anos/meses de início e término.
-- Aditivo e idempotente: rodar uma vez no SQL Editor do projeto controleturmas.
-- Nenhuma regra nova de bloqueio: as regras de recontratação RPA serão
-- confirmadas com a empresa antes de virarem trava no servidor.

alter table public.sector_teachers
  add column if not exists bond_type text not null default 'quadro'
    check (bond_type in ('quadro', 'rpa')),
  add column if not exists rpa_contract_type text
    check (rpa_contract_type is null or char_length(trim(rpa_contract_type)) between 1 and 120),
  add column if not exists rpa_contracted_hours numeric(8,2)
    check (rpa_contracted_hours is null or (rpa_contracted_hours >= 0 and rpa_contracted_hours <= 10000)),
  add column if not exists rpa_amount numeric(12,2)
    check (rpa_amount is null or rpa_amount >= 0),
  add column if not exists rpa_start_date date,
  add column if not exists rpa_end_date date,
;

alter table public.sector_classes
  add column if not exists course_type text
    check (course_type is null or course_type in ('tecnico', 'fic', 'nem_tecnico')),
  add column if not exists start_year integer
    check (start_year is null or start_year between 2000 and 2100),
  add column if not exists start_month integer
    check (start_month is null or start_month between 1 and 12),
  add column if not exists end_year integer
    check (end_year is null or end_year between 2000 and 2100),
  add column if not exists end_month integer
    check (end_month is null or end_month between 1 and 12),
;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'sector_teachers_rpa_period_check') then
    alter table public.sector_teachers add constraint sector_teachers_rpa_period_check
      check (rpa_start_date is null or rpa_end_date is null or rpa_end_date >= rpa_start_date);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'sector_classes_period_check') then
    alter table public.sector_classes add constraint sector_classes_period_check
      check (start_year is null or end_year is null or end_year >= start_year);
  end if;
end $$;
