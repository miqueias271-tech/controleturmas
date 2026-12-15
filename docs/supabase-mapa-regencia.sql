-- Controle de Turmas e Professores — Mapa da Regência (tipo de atividade)
-- Rodar no SQL Editor do projeto controleturmas (xgknjywakkktuzlpqyey),
-- DEPOIS de supabase-jornada-contrato.sql. Idempotente e ADITIVO.
-- Para desfazer: restaurar o cliente do commit a525961; as colunas novas
-- podem ficar (não afetam o cliente antigo). Se quiser voltar as regras
-- do servidor ao estado anterior, rode de novo o
-- supabase-jornada-contrato.sql e o supabase-instituicoes-setores.sql.
-- O que muda:
--  * sector_lessons ganha activity_type ('aula' | 'planejamento' | 'outra',
--    padrão 'aula'), teacher_id (professor da atividade; atividades de
--    planejamento/outras não precisam de U.C.) e activity_label;
--  * planejamento/outras contam na jornada e nos indicadores do contrato
--    (% em sala / planejamento / outras), mas NÃO como carga de U.C. e
--    NÃO bloqueiam a turma;
--  * conferência de jornada e conflito entre setores passam a somar
--    também as atividades sem U.C.

-- 1) Colunas novas -----------------------------------------------------------
alter table public.sector_lessons
  add column if not exists activity_type text not null default 'aula',
  add column if not exists teacher_id uuid references public.sector_teachers(id) on delete set null,
  add column if not exists activity_label text;

alter table public.sector_lessons drop constraint if exists sector_lessons_activity_check;
alter table public.sector_lessons add constraint sector_lessons_activity_check check (
  activity_type in ('aula', 'planejamento', 'outra')
  and (activity_label is null or char_length(activity_label) <= 160)
  and (uc_id is not null or teacher_id is not null)
);

-- Atividade sem U.C. (planejamento/outra direto para o professor).
alter table public.sector_lessons alter column uc_id drop not null;

-- Preenche o professor das aulas existentes a partir da U.C.
update public.sector_lessons l set teacher_id = u.teacher_id
  from public.sector_ucs u
 where u.id = l.uc_id and l.teacher_id is null and u.teacher_id is not null;

create index if not exists sector_lessons_teacher_idx on public.sector_lessons (teacher_id);

-- 2) Conferência de jornada somando atividades sem U.C. ----------------------
-- Mesmo núcleo de supabase-jornada-contrato.sql, trocando a origem do
-- professor da aula para coalesce(l.teacher_id, u.teacher_id).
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

  -- Sobreposição (qualquer setor, qualquer tipo de atividade): sempre bloqueia.
  select l.sector_id into v_overlap_sector
    from public.sector_lessons l left join public.sector_ucs u on u.id = l.uc_id
   where coalesce(l.teacher_id, u.teacher_id) = p_teacher and l.lesson_date = p_date
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id is distinct from p_exclude_uc)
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
    from public.sector_lessons l left join public.sector_ucs u on u.id = l.uc_id
   where coalesce(l.teacher_id, u.teacher_id) = p_teacher
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id is distinct from p_exclude_uc)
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
    from public.sector_lessons l left join public.sector_ucs u on u.id = l.uc_id
   where coalesce(l.teacher_id, u.teacher_id) = p_teacher
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id is distinct from p_exclude_uc)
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

  -- Carga do dia (todos os setores e tipos de atividade).
  select coalesce(sum(extract(epoch from (l.end_time - l.start_time)) / 3600), 0) into v_day_hours
    from public.sector_lessons l left join public.sector_ucs u on u.id = l.uc_id
   where coalesce(l.teacher_id, u.teacher_id) = p_teacher and l.lesson_date = p_date
     and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
     and (p_exclude_uc is null or l.uc_id is distinct from p_exclude_uc);
  if v_day_hours + v_new_hours > t.max_day_hours then
    severity := t.day_mode;
    message := 'Carga do dia: somando todos os setores, este professor ficaria com '
      || trim(to_char(v_day_hours + v_new_hours, 'FM999990.0')) || 'h neste dia, acima do limite de '
      || trim(to_char(t.max_day_hours, 'FM999990.0')) || 'h/dia do contrato.';
    return next;
  end if;

  -- Intrajornada: se o trabalho do dia passa do limite, precisa existir um
  -- intervalo de pelo menos intra_break_hours entre as atividades do dia.
  if v_day_hours + v_new_hours > t.intra_threshold_hours and t.intra_break_hours > 0 then
    with day_lessons as (
      select l.start_time as s, l.end_time as e
        from public.sector_lessons l left join public.sector_ucs u on u.id = l.uc_id
       where coalesce(l.teacher_id, u.teacher_id) = p_teacher and l.lesson_date = p_date
         and (p_exclude_lesson is null or l.id <> p_exclude_lesson)
         and (p_exclude_uc is null or l.uc_id is distinct from p_exclude_uc)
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

-- 3) Guard de aula/atividade --------------------------------------------------
-- Professor vem da atividade ou da U.C.; só 'aula' bloqueia a turma.
create or replace function public.sector_lessons_conflict_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare v_teacher uuid; v_sector uuid; v_class uuid; v_msg text;
begin
  if new.uc_id is not null then
    select u.teacher_id, u.sector_id, u.class_id into v_teacher, v_sector, v_class
      from public.sector_ucs u where u.id = new.uc_id;
  end if;
  v_teacher := coalesce(new.teacher_id, v_teacher);
  if new.teacher_id is null then new.teacher_id := v_teacher; end if;
  if new.sector_id is null then new.sector_id := v_sector; end if;
  if v_teacher is not null then
    perform pg_advisory_xact_lock(hashtextextended(v_teacher::text, 0));
    select message into v_msg
      from public.teacher_lesson_issues(v_teacher, new.lesson_date, new.start_time, new.end_time, new.id, null)
     where severity = 'block' limit 1;
    if v_msg is not null then raise exception '%', v_msg; end if;
  end if;
  if coalesce(new.activity_type, 'aula') = 'aula' and v_class is not null and exists (
    select 1 from public.sector_lessons l join public.sector_ucs u2 on u2.id = l.uc_id
     where u2.class_id = v_class and l.lesson_date = new.lesson_date
       and l.id <> new.id and coalesce(l.activity_type, 'aula') = 'aula'
       and new.start_time < l.end_time and l.start_time < new.end_time) then
    raise exception 'Esta turma já tem uma aula delegada neste dia e horário.';
  end if;
  return new;
end;
$$;
drop trigger if exists sector_lessons_conflict_guard on public.sector_lessons;
create trigger sector_lessons_conflict_guard
  before insert or update of uc_id, teacher_id, activity_type, lesson_date, start_time, end_time
  on public.sector_lessons for each row
  execute function public.sector_lessons_conflict_guard();

-- 4) Horas do dia somando atividades sem U.C. ---------------------------------
create or replace function public.teacher_day_hours(p_teacher uuid, p_date date)
returns numeric language plpgsql stable security definer set search_path = public
as $$
declare v numeric;
begin
  if not public.is_any_sector_io() then raise exception 'Sem permissão.'; end if;
  select coalesce(sum(extract(epoch from (l.end_time - l.start_time)) / 3600), 0) into v
    from public.sector_lessons l left join public.sector_ucs u on u.id = l.uc_id
   where coalesce(l.teacher_id, u.teacher_id) = p_teacher and l.lesson_date = p_date;
  return v;
end;
$$;
revoke all on function public.teacher_day_hours(uuid, date) from public, anon;
grant execute on function public.teacher_day_hours(uuid, date) to authenticated;

-- 5) RLS: professor lê também as atividades delegadas direto para ele ---------
drop policy if exists sector_lessons_select on public.sector_lessons;
create policy sector_lessons_select on public.sector_lessons for select to authenticated
  using (public.is_sector_io(sector_id)
         or teacher_id = public.sector_teacher_id()
         or exists (
           select 1 from public.sector_ucs u
            where u.id = sector_lessons.uc_id and u.teacher_id = public.sector_teacher_id()));
