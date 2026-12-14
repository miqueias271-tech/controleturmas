-- Controle de Turmas e Professores — Instituição → Setores → Professores
-- Rodar no SQL Editor do projeto controleturmas (xgknjywakkktuzlpqyey),
-- DEPOIS do supabase-setor-io-fase1.sql. Idempotente.
-- Regras centrais:
--  * professor pode estar em vários setores; I.O. é por setor;
--  * admin vê/gerencia tudo discretamente (sem selo novo na interface);
--  * delegar aula sobreposta para o mesmo professor em QUALQUER setor é
--    IMPEDIDO no servidor, sem revelar detalhes do outro setor;
--  * vínculo de professor usa conta já aprovada (sem convite, sem digitar
--    e-mail); vínculos antigos por e-mail continuam valendo.

-- 1) Instituições e setores -------------------------------------------------
create table if not exists public.institutions (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 1 and 200),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists institutions_name_uidx
  on public.institutions (lower(trim(name)));

create table if not exists public.sectors (
  id uuid primary key default gen_random_uuid(),
  institution_id uuid not null references public.institutions(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 1 and 160),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists sectors_inst_name_uidx
  on public.sectors (institution_id, lower(trim(name)));

-- Vínculo conta/professor ↔ setor. member_role: 'io' ou 'teacher'.
create table if not exists public.sector_members (
  id uuid primary key default gen_random_uuid(),
  sector_id uuid not null references public.sectors(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  teacher_id uuid references public.sector_teachers(id) on delete cascade,
  member_role text not null default 'teacher' check (member_role in ('io', 'teacher')),
  created_at timestamptz not null default now(),
  check (user_id is not null or teacher_id is not null)
);
create unique index if not exists sector_members_sector_user_uidx
  on public.sector_members (sector_id, user_id) where user_id is not null;
create unique index if not exists sector_members_sector_teacher_uidx
  on public.sector_members (sector_id, teacher_id) where teacher_id is not null;
create index if not exists sector_members_user_idx on public.sector_members (user_id);
create index if not exists sector_members_teacher_idx on public.sector_members (teacher_id);

-- 2) sector_id nas tabelas existentes ---------------------------------------
alter table public.sector_classes add column if not exists sector_id uuid references public.sectors(id) on delete cascade;
alter table public.sector_ucs     add column if not exists sector_id uuid references public.sectors(id) on delete cascade;
alter table public.sector_lessons add column if not exists sector_id uuid references public.sectors(id) on delete cascade;

-- 3) Migração: instituição e setor atuais; tudo já delegado cai neles ------
insert into public.institutions (name) values ('Faculdade SENAI Roberto Mange')
  on conflict (lower(trim(name))) do nothing;
insert into public.sectors (institution_id, name)
  select i.id, 'Energia e Automação' from public.institutions i
   where lower(trim(i.name)) = lower('Faculdade SENAI Roberto Mange')
  on conflict (institution_id, lower(trim(name))) do nothing;

update public.sector_classes c set sector_id = s.id
  from public.sectors s join public.institutions i on i.id = s.institution_id
 where c.sector_id is null and s.name = 'Energia e Automação'
   and i.name = 'Faculdade SENAI Roberto Mange';
update public.sector_ucs u set sector_id = c.sector_id
  from public.sector_classes c where u.class_id = c.id and u.sector_id is null;
update public.sector_lessons l set sector_id = u.sector_id
  from public.sector_ucs u where l.uc_id = u.id and l.sector_id is null;

-- Professores já cadastrados viram membros do setor atual;
-- quem já era I.O. (papel global) vira I.O. desse setor.
insert into public.sector_members (sector_id, user_id, teacher_id, member_role)
  select s.id, t.user_id, t.id, 'teacher'
    from public.sector_teachers t
    cross join public.sectors s join public.institutions i on i.id = s.institution_id
   where s.name = 'Energia e Automação' and i.name = 'Faculdade SENAI Roberto Mange'
  on conflict do nothing;
insert into public.sector_members (sector_id, user_id, teacher_id, member_role)
  select s.id, p.id, t.id, 'io'
    from public.profiles p
    left join public.sector_teachers t on t.user_id = p.id
    cross join public.sectors s join public.institutions i on i.id = s.institution_id
   where p.role = 'io' and p.status = 'active'
     and s.name = 'Energia e Automação' and i.name = 'Faculdade SENAI Roberto Mange'
  on conflict (sector_id, user_id) where user_id is not null
  do update set member_role = 'io';

-- 4) Funções auxiliares (SECURITY DEFINER, sem recursão de RLS) --------------
create or replace function public.is_sector_io(p_sector uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.is_admin() or exists (
        select 1 from public.sector_members m
         where m.sector_id = p_sector and m.user_id = auth.uid() and m.member_role = 'io')
      and exists (select 1 from public.profiles where id = auth.uid() and status = 'active'); $$;

create or replace function public.is_any_sector_io()
returns boolean language sql stable security definer set search_path = public
as $$ select public.is_admin() or exists (
        select 1 from public.sector_members m
         where m.user_id = auth.uid() and m.member_role = 'io')
      and exists (select 1 from public.profiles where id = auth.uid() and status = 'active'); $$;

create or replace function public.is_sector_member(p_sector uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.sector_members m
                      where m.sector_id = p_sector
                        and (m.user_id = auth.uid() or m.teacher_id = public.sector_teacher_id())); $$;

-- Contas aprovadas que I.O./admin podem vincular (só nome e e-mail).
create or replace function public.list_linkable_accounts()
returns table (id uuid, display_name text, email text)
language plpgsql stable security definer set search_path = public
as $$
begin
  if not public.is_any_sector_io() then
    raise exception 'Sem permissão para listar contas.';
  end if;
  return query select p.id, p.display_name, p.email
                 from public.profiles p where p.status = 'active'
                order by p.display_name nulls last, p.email;
end;
$$;

-- Vincula conta aprovada a um setor como professor (cria/reusa o cadastro
-- do professor pelo e-mail da conta). Sem convite e sem digitar e-mail.
create or replace function public.link_account_to_sector(p_sector uuid, p_user uuid)
returns uuid language plpgsql security definer set search_path = public
as $$
declare v_email text; v_name text; v_teacher uuid; v_member uuid;
begin
  if not public.is_sector_io(p_sector) then
    raise exception 'Você não gerencia este setor.';
  end if;
  select email, display_name into v_email, v_name
    from public.profiles where id = p_user and status = 'active';
  if v_email is null then raise exception 'Conta não encontrada ou ainda não aprovada.'; end if;
  select id into v_teacher from public.sector_teachers
   where user_id = p_user or lower(trim(email)) = lower(trim(v_email)) limit 1;
  if v_teacher is null then
    insert into public.sector_teachers (name, email, user_id)
    values (coalesce(nullif(trim(v_name), ''), v_email), lower(trim(v_email)), p_user)
    returning id into v_teacher;
  else
    update public.sector_teachers set user_id = p_user, updated_at = now()
     where id = v_teacher and user_id is null;
  end if;
  insert into public.sector_members (sector_id, user_id, teacher_id, member_role)
  values (p_sector, p_user, v_teacher, 'teacher')
  on conflict (sector_id, user_id) where user_id is not null
  do update set teacher_id = excluded.teacher_id
  returning id into v_member;
  return v_member;
end;
$$;

-- Nomeia/remove I.O. de um setor (só admin). Mantém profiles.role em sincronia.
create or replace function public.set_sector_io(p_sector uuid, p_user uuid, p_enable boolean)
returns void language plpgsql security definer set search_path = public
as $$
declare v_teacher uuid;
begin
  if not public.is_admin() then raise exception 'Só o administrador geral nomeia o I.O. de um setor.'; end if;
  if p_enable then
    select id into v_teacher from public.sector_teachers where user_id = p_user limit 1;
    insert into public.sector_members (sector_id, user_id, teacher_id, member_role)
    values (p_sector, p_user, v_teacher, 'io')
    on conflict (sector_id, user_id) where user_id is not null
    do update set member_role = 'io';
    update public.profiles set role = 'io' where id = p_user and role = 'user';
  else
    update public.sector_members set member_role = 'teacher'
     where sector_id = p_sector and user_id = p_user and member_role = 'io';
    if not exists (select 1 from public.sector_members
                    where user_id = p_user and member_role = 'io') then
      update public.profiles set role = 'user' where id = p_user and role = 'io';
    end if;
  end if;
end;
$$;

-- Total de horas delegadas do professor num dia, somando TODOS os setores.
-- Devolve só o número (nenhum detalhe de outro setor) para o alerta de 10h.
create or replace function public.teacher_day_hours(p_teacher uuid, p_date date)
returns numeric language plpgsql stable security definer set search_path = public
as $$
declare v numeric;
begin
  if not public.is_any_sector_io() then raise exception 'Sem permissão.'; end if;
  select coalesce(sum(extract(epoch from (l.end_time - l.start_time)) / 3600), 0) into v
    from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
   where u.teacher_id = p_teacher and l.lesson_date = p_date;
  return v;
end;
$$;

revoke all on function public.is_sector_io(uuid) from public, anon;
grant execute on function public.is_sector_io(uuid) to authenticated;
revoke all on function public.is_any_sector_io() from public, anon;
grant execute on function public.is_any_sector_io() to authenticated;
revoke all on function public.is_sector_member(uuid) from public, anon;
grant execute on function public.is_sector_member(uuid) to authenticated;
revoke all on function public.list_linkable_accounts() from public, anon;
grant execute on function public.list_linkable_accounts() to authenticated;
revoke all on function public.link_account_to_sector(uuid, uuid) from public, anon;
grant execute on function public.link_account_to_sector(uuid, uuid) to authenticated;
revoke all on function public.set_sector_io(uuid, uuid, boolean) from public, anon;
grant execute on function public.set_sector_io(uuid, uuid, boolean) to authenticated;
revoke all on function public.teacher_day_hours(uuid, date) from public, anon;
grant execute on function public.teacher_day_hours(uuid, date) to authenticated;

-- 5) Bloqueio de conflito entre setores (servidor) ---------------------------
create or replace function public.sector_lessons_conflict_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare v_teacher uuid; v_sector uuid; v_class uuid; v_other_sector uuid;
begin
  select u.teacher_id, u.sector_id, u.class_id into v_teacher, v_sector, v_class
    from public.sector_ucs u where u.id = new.uc_id;
  if new.sector_id is null then new.sector_id := v_sector; end if;
  if v_teacher is not null then
    perform pg_advisory_xact_lock(hashtextextended(v_teacher::text || new.lesson_date::text, 0));
    select l.sector_id into v_other_sector
      from public.sector_lessons l join public.sector_ucs u2 on u2.id = l.uc_id
     where u2.teacher_id = v_teacher and l.lesson_date = new.lesson_date
       and l.id <> new.id
       and new.start_time < l.end_time and l.start_time < new.end_time
     limit 1;
    if found then
      if v_other_sector is distinct from v_sector then
        raise exception 'Este professor já tem uma delegação neste dia e horário em outro setor.';
      else
        raise exception 'Este professor já tem uma aula delegada neste dia e horário neste setor.';
      end if;
    end if;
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

-- Trocar o professor de uma U.C. também não pode criar sobreposição.
create or replace function public.sector_ucs_teacher_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if new.teacher_id is not null and new.teacher_id is distinct from old.teacher_id then
    perform pg_advisory_xact_lock(hashtextextended(new.teacher_id::text, 0));
    if exists (select 1
                 from public.sector_lessons l
                 join public.sector_lessons l2
                   on l2.lesson_date = l.lesson_date and l2.id <> l.id
                  and l.start_time < l2.end_time and l2.start_time < l.end_time
                 join public.sector_ucs u2 on u2.id = l2.uc_id
                where l.uc_id = new.id and u2.teacher_id = new.teacher_id) then
      raise exception 'Este professor já tem uma delegação em dia e horário sobrepostos a aulas desta U.C.';
    end if;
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

-- 6) RLS ----------------------------------------------------------------------
alter table public.institutions   enable row level security;
alter table public.sectors        enable row level security;
alter table public.sector_members enable row level security;
grant select, insert, update, delete on public.institutions   to authenticated;
grant select, insert, update, delete on public.sectors        to authenticated;
grant select, insert, update, delete on public.sector_members to authenticated;

drop policy if exists institutions_select on public.institutions;
create policy institutions_select on public.institutions for select to authenticated
  using (public.is_admin() or exists (
    select 1 from public.sectors s where s.institution_id = institutions.id
      and public.is_sector_member(s.id)));
drop policy if exists institutions_write on public.institutions;
create policy institutions_write on public.institutions for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists sectors_select on public.sectors;
create policy sectors_select on public.sectors for select to authenticated
  using (public.is_admin() or public.is_sector_member(id));
drop policy if exists sectors_write on public.sectors;
create policy sectors_write on public.sectors for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists sector_members_select on public.sector_members;
create policy sector_members_select on public.sector_members for select to authenticated
  using (public.is_admin() or public.is_sector_io(sector_id)
         or user_id = auth.uid() or teacher_id = public.sector_teacher_id());
-- I.O. vincula/desvincula professores do setor dele; nomear I.O. é só admin
-- (via set_sector_io). Admin gerencia tudo.
drop policy if exists sector_members_write on public.sector_members;
create policy sector_members_write on public.sector_members for all to authenticated
  using (public.is_admin() or (public.is_sector_io(sector_id) and member_role = 'teacher'))
  with check (public.is_admin() or (public.is_sector_io(sector_id) and member_role = 'teacher'));

-- Tabelas do setor: leitura/escrita restritas ao setor.
drop policy if exists sector_classes_select on public.sector_classes;
create policy sector_classes_select on public.sector_classes for select to authenticated
  using (public.is_sector_io(sector_id) or exists (
    select 1 from public.sector_ucs u
     where u.class_id = sector_classes.id and u.teacher_id = public.sector_teacher_id()));
drop policy if exists sector_classes_write on public.sector_classes;
create policy sector_classes_write on public.sector_classes for all to authenticated
  using (public.is_sector_io(sector_id)) with check (public.is_sector_io(sector_id));

drop policy if exists sector_teachers_select on public.sector_teachers;
create policy sector_teachers_select on public.sector_teachers for select to authenticated
  using (public.is_admin() or user_id = auth.uid() or exists (
    select 1 from public.sector_members m
     where m.teacher_id = sector_teachers.id and public.is_sector_io(m.sector_id)));
drop policy if exists sector_teachers_write on public.sector_teachers;
create policy sector_teachers_write on public.sector_teachers for all to authenticated
  using (public.is_any_sector_io()) with check (public.is_any_sector_io());

drop policy if exists sector_ucs_select on public.sector_ucs;
create policy sector_ucs_select on public.sector_ucs for select to authenticated
  using (public.is_sector_io(sector_id) or teacher_id = public.sector_teacher_id());
drop policy if exists sector_ucs_write on public.sector_ucs;
create policy sector_ucs_write on public.sector_ucs for all to authenticated
  using (public.is_sector_io(sector_id)) with check (public.is_sector_io(sector_id));

drop policy if exists sector_lessons_select on public.sector_lessons;
create policy sector_lessons_select on public.sector_lessons for select to authenticated
  using (public.is_sector_io(sector_id) or exists (
    select 1 from public.sector_ucs u
     where u.id = sector_lessons.uc_id and u.teacher_id = public.sector_teacher_id()));
drop policy if exists sector_lessons_write on public.sector_lessons;
create policy sector_lessons_write on public.sector_lessons for all to authenticated
  using (public.is_sector_io(sector_id)) with check (public.is_sector_io(sector_id));
