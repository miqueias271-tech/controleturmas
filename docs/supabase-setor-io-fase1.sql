-- Controle de Turmas e Professores — Gestão de setor (I.O.) — FASE 1
-- Rodar no SQL Editor do projeto controleturmas (xgknjywakkktuzlpqyey).
-- Idempotente: pode rodar de novo sem duplicar políticas.
-- Papéis: user (professor), supervisor (Agenda), io (Instrutor Orientador), admin.
-- Regra central: professor lê SOMENTE o que foi delegado ao vínculo dele
-- (sector_teachers.user_id = auth.uid()); escrita do setor só io/admin ativos.

-- 1) Papel 'io' ------------------------------------------------------------
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check
  check (role in ('user', 'supervisor', 'io', 'admin'));

-- 2) Tabelas do setor -------------------------------------------------------
create table if not exists public.sector_classes (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 1 and 120),
  shift text check (shift in ('manha', 'tarde', 'noite')),
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.sector_teachers (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 1 and 160),
  email text not null check (char_length(trim(email)) between 3 and 200),
  user_id uuid unique references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists sector_teachers_email_uidx
  on public.sector_teachers (lower(trim(email)));

create table if not exists public.sector_ucs (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null references public.sector_classes(id) on delete cascade,
  teacher_id uuid references public.sector_teachers(id) on delete set null,
  name text not null check (char_length(trim(name)) between 1 and 200),
  workload_hours numeric(8,2) not null default 0 check (workload_hours >= 0 and workload_hours <= 10000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.sector_lessons (
  id uuid primary key default gen_random_uuid(),
  uc_id uuid not null references public.sector_ucs(id) on delete cascade,
  lesson_date date not null,
  start_time time not null,
  end_time time not null,
  room text check (room is null or char_length(room) <= 80),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_time > start_time)
);
create index if not exists sector_lessons_date_idx on public.sector_lessons (lesson_date);
create index if not exists sector_ucs_teacher_idx on public.sector_ucs (teacher_id);
create index if not exists sector_ucs_class_idx on public.sector_ucs (class_id);
create index if not exists sector_lessons_uc_idx on public.sector_lessons (uc_id);

-- 3) Funções auxiliares (SECURITY DEFINER, sem recursão de RLS) --------------
create or replace function public.is_io_or_admin()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles
                     where id = auth.uid() and role in ('io', 'admin') and status = 'active'); $$;

create or replace function public.sector_teacher_id()
returns uuid language sql stable security definer set search_path = public
as $$ select id from public.sector_teachers where user_id = auth.uid() limit 1; $$;

-- Vínculo automático seguro: só vincula o e-mail da própria conta autenticada,
-- e só se o vínculo ainda estiver sem dono. Não aceita parâmetro do cliente.
create or replace function public.claim_sector_teacher()
returns uuid language plpgsql security definer set search_path = public
as $$
declare
  v_email text;
  v_id uuid;
begin
  if auth.uid() is null then return null; end if;
  if not exists (select 1 from public.profiles where id = auth.uid() and status = 'active') then
    return null;
  end if;
  select id into v_id from public.sector_teachers where user_id = auth.uid() limit 1;
  if v_id is not null then return v_id; end if;
  select lower(trim(email)) into v_email from auth.users where id = auth.uid();
  if v_email is null then return null; end if;
  update public.sector_teachers
     set user_id = auth.uid(), updated_at = now()
   where lower(trim(email)) = v_email and user_id is null
   returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.claim_sector_teacher() from public, anon;
grant execute on function public.claim_sector_teacher() to authenticated;
revoke all on function public.is_io_or_admin() from public, anon;
grant execute on function public.is_io_or_admin() to authenticated;
revoke all on function public.sector_teacher_id() from public, anon;
grant execute on function public.sector_teacher_id() to authenticated;

-- 4) RLS ---------------------------------------------------------------------
alter table public.sector_classes  enable row level security;
alter table public.sector_teachers enable row level security;
alter table public.sector_ucs      enable row level security;
alter table public.sector_lessons  enable row level security;

grant select, insert, update, delete on public.sector_classes  to authenticated;
grant select, insert, update, delete on public.sector_teachers to authenticated;
grant select, insert, update, delete on public.sector_ucs      to authenticated;
grant select, insert, update, delete on public.sector_lessons  to authenticated;

-- Leitura: io/admin veem tudo; professor vê só o dele.
drop policy if exists sector_classes_select on public.sector_classes;
create policy sector_classes_select on public.sector_classes for select to authenticated
  using (public.is_io_or_admin() or exists (
    select 1 from public.sector_ucs u
    where u.class_id = sector_classes.id and u.teacher_id = public.sector_teacher_id()));

drop policy if exists sector_teachers_select on public.sector_teachers;
create policy sector_teachers_select on public.sector_teachers for select to authenticated
  using (public.is_io_or_admin() or user_id = auth.uid());

drop policy if exists sector_ucs_select on public.sector_ucs;
create policy sector_ucs_select on public.sector_ucs for select to authenticated
  using (public.is_io_or_admin() or teacher_id = public.sector_teacher_id());

drop policy if exists sector_lessons_select on public.sector_lessons;
create policy sector_lessons_select on public.sector_lessons for select to authenticated
  using (public.is_io_or_admin() or exists (
    select 1 from public.sector_ucs u
    where u.id = sector_lessons.uc_id and u.teacher_id = public.sector_teacher_id()));

-- Escrita: somente io/admin ativos. Professor não escreve nada do setor.
drop policy if exists sector_classes_write on public.sector_classes;
create policy sector_classes_write on public.sector_classes for all to authenticated
  using (public.is_io_or_admin()) with check (public.is_io_or_admin());

drop policy if exists sector_teachers_write on public.sector_teachers;
create policy sector_teachers_write on public.sector_teachers for all to authenticated
  using (public.is_io_or_admin()) with check (public.is_io_or_admin());

drop policy if exists sector_ucs_write on public.sector_ucs;
create policy sector_ucs_write on public.sector_ucs for all to authenticated
  using (public.is_io_or_admin()) with check (public.is_io_or_admin());

drop policy if exists sector_lessons_write on public.sector_lessons;
create policy sector_lessons_write on public.sector_lessons for all to authenticated
  using (public.is_io_or_admin()) with check (public.is_io_or_admin());

-- Nota: o guard_profiles_privileged_columns existente já impede não-admin
-- (inclusive io) de alterar role/status — só admin nomeia I.O.
-- Teste de RLS (simulação, opcional, no SQL Editor):
--   set role authenticated;
--   select set_config('request.jwt.claims', '{"sub":"<uuid-do-professor-A>","role":"authenticated"}', true);
--   select * from public.sector_ucs;   -- deve vir só as U.C.s do professor A
--   reset role;
