-- Controle de Turmas e Professores — Contrato do professor e jornada
-- Rodar no SQL Editor do projeto controleturmas (xgknjywakkktuzlpqyey),
-- DEPOIS de supabase-instituicoes-setores.sql. Idempotente e ADITIVO:
-- só adiciona colunas/funções e substitui funções de conferência.
-- Para desfazer: restaurar o cliente do commit d19d3ef; as colunas novas
-- podem ficar (não afetam o cliente antigo). Se quiser remover as regras
-- do servidor, basta rodar de novo o supabase-instituicoes-setores.sql
-- (ele recria o guard anterior) — o contrato continua salvo nas colunas.
-- Regras centrais (somando TODOS os setores do professor):
--  * sobreposição de aula do mesmo professor: sempre bloqueia;
--  * interjornada (descanso entre jornadas, padrão 11h): bloqueia ou
--    avisa, conforme o contrato; a mensagem diz quando o descanso se
--    completa, sem revelar detalhes de outro setor;
--  * limite de horas/dia (padrão 10h) e intrajornada (intervalo mínimo
--    quando a jornada do dia passa do limite, padrão >6h → 1h):
--    bloqueiam ou avisam, conforme o contrato.

-- 1) Contrato do professor (colunas em sector_teachers) ---------------------
alter table public.sector_teachers
  add column if not exists contract_hours numeric(8,2),
  add column if not exists contract_period text not null default 'weekly',
  add column if not exists max_day_hours numeric(5,2) not null default 10,
  add column if not exists interjornada_hours numeric(5,2) not null default 11,
  add column if not exists intra_threshold_hours numeric(5,2) not null default 6,
  add column if not exists intra_break_hours numeric(5,2) not null default 1,
  add column if not exists inter_mode text not null default 'block',
  add column if not exists day_mode text not null default 'warn',
  add column if not exists intra_mode text not null default 'warn';

alter table public.sector_teachers drop constraint if exists sector_teachers_contract_check;
alter table public.sector_teachers add constraint sector_teachers_contract_check check (
  (contract_hours is null or (contract_hours >= 0 and contract_hours <= 1000))
  and contract_period in ('weekly', 'monthly')
  and max_day_hours > 0 and max_day_hours <= 24
  and interjornada_hours >= 0 and interjornada_hours <= 24
  and intra_threshold_hours >= 0 and intra_threshold_hours <= 24
  and intra_break_hours >= 0 and intra_break_hours <= 12
  and inter_mode in ('block', 'warn')
  and day_mode in ('block', 'warn')
  and intra_mode in ('block', 'warn')
);

-- 2) Bloco padrão da U.C. (para cálculo de dias e Marcar dias) --------------
alter table public.sector_ucs
  add column if not exists default_start time,
  add column if not exists default_end time,
  add column if not exists default_room text;
alter table public.sector_ucs drop constraint if exists sector_ucs_default_block_check;
alter table public.sector_ucs add constraint sector_ucs_default_block_check check (
  (default_start is null and default_end is null)
  or (default_start is not null and default_end is not null and default_end > default_start)
);

-- 3) Conferência de jornada (núcleo, usado por trigger e RPC) ---------------
-- Devolve linhas (severity 'block'|'warn', message) para uma aula hipotética
-- do professor, somando todos os setores. p_exclude_lesson ignora uma aula
-- (edição); p_exclude_uc ignora as aulas de uma U.C. (troca de professor).
create or replace function public.teacher_lesson_issues(
  p_teacher uuid, p_date date, p_start time, p_end time,
  p_exclude_lesson uuid default null, p_exclude_uc uuid default null)
returns table (severity text, message text)
language plpgsql stable security definer set search_path = public
as $$
declare
  t record;
  v_overlap_sector uuid;
  v_prev_end timestamp;
  v_next_start timestamp;
  v_rest numeric;
  v_day_hours numeric;
  v_max_gap numeric;
  v_new_hours numeric := extract(epoch from (p_end - p_start)) / 3600;
begin
  if p_teacher is null then return; end if;
  select * into t from public.sector_teachers where id = p_teacher;
  if not found then return; end if;

  -- Sobreposição (qualquer setor): sempre bloqueia.
  select l.sector_id into v_overlap_sector
    from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
   where u.teacher_id = p_teacher and l.lesson_date = p_date
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id <> p_exclude_uc)
     and p_start < l.end_time and l.start_time < p_end
   limit 1;
  if found then
    severity := 'block';
    message := 'Este professor já tem uma delegação neste dia e horário'
               || case when v_overlap_sector is not null then ' (pode ser em outro setor).' else '.' end;
    return next;
  end if;

  -- Interjornada: descanso entre o fim da jornada anterior e este início,
  -- e entre este término e o início da jornada seguinte.
  select max(l.lesson_date + l.end_time) into v_prev_end
    from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
   where u.teacher_id = p_teacher
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id <> p_exclude_uc)
     and (l.lesson_date + l.end_time) <= (p_date + p_start)
     and l.lesson_date >= p_date - 2;
  if v_prev_end is not null and v_prev_end::date < p_date then
    v_rest := extract(epoch from ((p_date + p_start) - v_prev_end)) / 3600;
    if v_rest < t.interjornada_hours then
      severity := t.inter_mode;
      message := 'Interjornada: este professor termina às ' || to_char(v_prev_end, 'HH24:MI')
        || ' no dia anterior; o descanso mínimo de ' || trim(to_char(t.interjornada_hours, 'FM999990.0')) || 'h'
        || ' só se completa às ' || to_char(v_prev_end + (t.interjornada_hours || ' hours')::interval, 'HH24:MI')
        || '. Delegue a partir desse horário.';
      return next;
    end if;
  end if;
  select min(l.lesson_date + l.start_time) into v_next_start
    from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
   where u.teacher_id = p_teacher
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id <> p_exclude_uc)
     and (l.lesson_date + l.start_time) >= (p_date + p_end)
     and l.lesson_date <= p_date + 2;
  if v_next_start is not null and v_next_start::date > p_date then
    v_rest := extract(epoch from (v_next_start - (p_date + p_end))) / 3600;
    if v_rest < t.interjornada_hours then
      severity := t.inter_mode;
      message := 'Interjornada: este professor começa às ' || to_char(v_next_start, 'HH24:MI')
        || ' no dia seguinte; para o descanso mínimo de ' || trim(to_char(t.interjornada_hours, 'FM999990.0')) || 'h'
        || ' esta aula precisaria terminar até às '
        || to_char(v_next_start - (t.interjornada_hours || ' hours')::interval, 'HH24:MI') || '.';
      return next;
    end if;
  end if;

  -- Carga do dia (todos os setores).
  select coalesce(sum(extract(epoch from (l.end_time - l.start_time)) / 3600), 0) into v_day_hours
    from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
   where u.teacher_id = p_teacher and l.lesson_date = p_date
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id <> p_exclude_uc);
  if v_day_hours + v_new_hours > t.max_day_hours then
    severity := t.day_mode;
    message := 'Carga do dia: somando todos os setores, este professor ficaria com '
      || trim(to_char(v_day_hours + v_new_hours, 'FM999990.0')) || 'h neste dia, acima do limite de '
      || trim(to_char(t.max_day_hours, 'FM999990.0')) || 'h/dia do contrato.';
    return next;
  end if;

  -- Intrajornada: se o trabalho do dia passa do limite, precisa existir um
  -- intervalo de pelo menos intra_break_hours entre aulas do dia.
  if v_day_hours + v_new_hours > t.intra_threshold_hours and t.intra_break_hours > 0 then
    with day_lessons as (
      select l.start_time as s, l.end_time as e
        from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
       where u.teacher_id = p_teacher and l.lesson_date = p_date
         and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
         and (p_exclude_uc is null or l.uc_id <> p_exclude_uc)
      union all select p_start, p_end
    ), ordered as (
      select s, e, lag(e) over (order by s) as prev_e from day_lessons
    )
    select coalesce(max(extract(epoch from (s - prev_e)) / 3600), 0) into v_max_gap
      from ordered where prev_e is not null;
    if coalesce(v_max_gap, 0) < t.intra_break_hours then
      severity := t.intra_mode;
      message := 'Intrajornada: a jornada deste dia passa de '
        || trim(to_char(t.intra_threshold_hours, 'FM999990.0')) || 'h sem um intervalo de pelo menos '
        || trim(to_char(t.intra_break_hours, 'FM999990.0')) || 'h entre as aulas.';
      return next;
    end if;
  end if;
  return;
end;
$$;
revoke all on function public.teacher_lesson_issues(uuid, date, time, time, uuid, uuid) from public, anon, authenticated;

-- RPC para o cliente conferir antes de delegar (só I.O./admin; devolve só
-- mensagens genéricas, nenhum detalhe de outro setor).
create or replace function public.teacher_lesson_check(
  p_teacher uuid, p_date date, p_start time, p_end time,
  p_exclude_lesson uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public
as $$
declare v_blockers jsonb; v_warnings jsonb;
begin
  if not public.is_any_sector_io() then raise exception 'Sem permissão.'; end if;
  select coalesce(jsonb_agg(message) filter (where severity = 'block'), '[]'::jsonb),
         coalesce(jsonb_agg(message) filter (where severity = 'warn'), '[]'::jsonb)
    into v_blockers, v_warnings
    from public.teacher_lesson_issues(p_teacher, p_date, p_start, p_end, p_exclude_lesson, null);
  return jsonb_build_object('blockers', v_blockers, 'warnings', v_warnings);
end;
$$;
revoke all on function public.teacher_lesson_check(uuid, date, time, time, uuid) from public, anon;
grant execute on function public.teacher_lesson_check(uuid, date, time, time, uuid) to authenticated;

-- 4) Guard de aula: sobreposição + turma + regras de jornada em modo block --
create or replace function public.sector_lessons_conflict_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare v_teacher uuid; v_sector uuid; v_class uuid; v_msg text;
begin
  select u.teacher_id, u.sector_id, u.class_id into v_teacher, v_sector, v_class
    from public.sector_ucs u where u.id = new.uc_id;
  if new.sector_id is null then new.sector_id := v_sector; end if;
  if v_teacher is not null then
    perform pg_advisory_xact_lock(hashtextextended(v_teacher::text, 0));
    select message into v_msg
      from public.teacher_lesson_issues(v_teacher, new.lesson_date, new.start_time, new.end_time, new.id, null)
     where severity = 'block' limit 1;
    if v_msg is not null then raise exception '%', v_msg; end if;
  end if;
  if exists (select 1 from public.sector_lessons l join public.sector_ucs u2 on u2.id = l.uc_id
              where u2.class_id = v_class and l.lesson_date = new.lesson_date
                and l.id <> new.id
                and new.start_time < l.end_time and l.start_time < new.end_time) then
    raise exception 'Esta turma já tem uma aula delegada neste dia e horário.';
  end if;
  return new;
end;
$$;
drop trigger if exists sector_lessons_conflict_guard on public.sector_lessons;
create trigger sector_lessons_conflict_guard
  before insert or update of uc_id, lesson_date, start_time, end_time
  on public.sector_lessons for each row
  execute function public.sector_lessons_conflict_guard();

-- 5) Trocar o professor da U.C.: mesma conferência em todas as aulas dela ---
create or replace function public.sector_ucs_teacher_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare r record; v_msg text;
begin
  if new.teacher_id is not null and new.teacher_id is distinct from old.teacher_id then
    perform pg_advisory_xact_lock(hashtextextended(new.teacher_id::text, 0));
    for r in select l.lesson_date, l.start_time, l.end_time
               from public.sector_lessons l where l.uc_id = new.id
               order by l.lesson_date, l.start_time loop
      select message into v_msg
        from public.teacher_lesson_issues(new.teacher_id, r.lesson_date, r.start_time, r.end_time, null, new.id)
       where severity = 'block' limit 1;
      if v_msg is not null then
        raise exception 'Não é possível delegar esta U.C. a este professor: % (aula de %)', v_msg, to_char(r.lesson_date, 'DD/MM/YYYY');
      end if;
    end loop;
  end if;
  if new.sector_id is null then
    select sector_id into new.sector_id from public.sector_classes where id = new.class_id;
  end if;
  return new;
end;
$$;
drop trigger if exists sector_ucs_teacher_guard on public.sector_ucs;
create trigger sector_ucs_teacher_guard
  before insert or update of teacher_id, class_id
  on public.sector_ucs for each row
  execute function public.sector_ucs_teacher_guard();

-- 6) Contrato: só I.O. do setor do professor (ou admin) edita ---------------
drop policy if exists sector_teachers_write on public.sector_teachers;
drop policy if exists sector_teachers_insert on public.sector_teachers;
create policy sector_teachers_insert on public.sector_teachers for insert to authenticated
  with check (public.is_any_sector_io());
drop policy if exists sector_teachers_update on public.sector_teachers;
create policy sector_teachers_update on public.sector_teachers for update to authenticated
  using (public.is_admin() or exists (
    select 1 from public.sector_members m
     where m.teacher_id = sector_teachers.id and public.is_sector_io(m.sector_id)))
  with check (public.is_admin() or exists (
    select 1 from public.sector_members m
     where m.teacher_id = sector_teachers.id and public.is_sector_io(m.sector_id)));
drop policy if exists sector_teachers_delete on public.sector_teachers;
create policy sector_teachers_delete on public.sector_teachers for delete to authenticated
  using (public.is_admin() or exists (
    select 1 from public.sector_members m
     where m.teacher_id = sector_teachers.id and public.is_sector_io(m.sector_id)));
