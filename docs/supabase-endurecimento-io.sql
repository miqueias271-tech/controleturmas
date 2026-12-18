-- =====================================================================
-- Controle de Turmas e Professores — Endurecimento do painel I.O.
-- (auditoria BugHunter, 18/12/2026)
--
-- COMO RODAR: SQL Editor do projeto controleturmas, DEPOIS de todos os
-- SQLs anteriores (setor-io-fase1, instituicoes-setores, jornada-contrato,
-- mapa-regencia, cadastro-rpa-turmas, evento-turma, plano-de-curso).
-- Idempotente: pode rodar de novo sem duplicar nada.
-- NÃO rode sem ler os riscos no fim deste arquivo.
--
-- O QUE FECHA (achados da auditoria):
--  1. Conta pendente/bloqueada ou professor DESVINCULADO do setor ainda
--     lia regência: sector_teacher_id() e is_sector_member() não exigiam
--     conta ativa nem vínculo vigente com o setor da linha.
--  2. I.O. podia, via API direta, trocar user_id/e-mail de um professor
--     (roubar/entregar a regência de outra conta; e-mail trocado permite
--     claim_sector_teacher() pela conta dona do novo e-mail) e cadastrar
--     professor já com user_id de qualquer conta.
--  3. Coerência entre setores não era conferida: U.C. com sector_id de um
--     setor e turma de outro, professor delegado sem ser membro do setor,
--     aula com setor diferente da U.C., turma ligada a plano de outro
--     setor, U.C. do plano com módulo de outro plano etc.
--  4. O segundo professor de uma U.C. dividida (teacher2_id) não lia a
--     própria U.C./aulas/turma nas políticas de select.
--  5. Evento duplicado dentro do mesmo setor era aceito.
--
-- PRINCÍPIO: os guardas de escrita valem para requisições da API
-- (current_user = 'authenticated') de quem NÃO é administrador geral.
-- Funções SECURITY DEFINER legítimas (link_account_to_sector,
-- claim_sector_teacher, set_sector_io) rodam como dona das tabelas e
-- continuam funcionando; seeds rodados no SQL Editor também.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0) Conferências ANTES de aplicar (rode separado e olhe o resultado):
--    a) Eventos duplicados no mesmo setor (o índice único do passo 6
--       FALHA se houver duplicado — corrija os dados antes):
--   select sector_id, lower(trim(evento)) as evento, count(*)
--     from public.sector_classes
--    where evento is not null and trim(evento) <> ''
--    group by 1, 2 having count(*) > 1;
--    b) U.C.s/aulas com setor incoerente já gravadas (o guarda novo só
--       impede gravações novas; linhas antigas incoerentes continuam
--       visíveis ao I.O. do sector_id gravado — corrija se aparecer):
--   select u.id, u.name, u.sector_id as setor_uc, c.sector_id as setor_turma
--     from public.sector_ucs u join public.sector_classes c on c.id = u.class_id
--    where u.sector_id is distinct from c.sector_id;
--   select l.id, l.sector_id as setor_aula, u.sector_id as setor_uc
--     from public.sector_lessons l join public.sector_ucs u on u.id = l.uc_id
--    where l.sector_id is distinct from u.sector_id;
--    c) Professores delegados sem vínculo de membro no setor da U.C.
--       (depois do passo 2 eles deixam de LER a regência até serem
--       vinculados de novo — confira se é o esperado):
--   select distinct t.name, t.email, u.sector_id
--     from public.sector_ucs u
--     join public.sector_teachers t on t.id in (u.teacher_id, u.teacher2_id)
--    where not exists (select 1 from public.sector_members m
--                       where m.sector_id = u.sector_id and m.teacher_id = t.id);
-- ---------------------------------------------------------------------

-- 1) Conta ativa como pré-requisito de qualquer leitura do setor -------
create or replace function public.is_active_account()
returns boolean language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.profiles
                      where id = auth.uid() and status = 'active'); $$;

-- O vínculo "sou este professor" só vale com a conta ativa.
create or replace function public.sector_teacher_id()
returns uuid language sql stable security definer set search_path = public
as $$ select t.id from public.sector_teachers t
       join public.profiles p on p.id = t.user_id and p.status = 'active'
      where t.user_id = auth.uid() limit 1; $$;

-- Membro do setor só conta com a conta ativa.
create or replace function public.is_sector_member(p_sector uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.is_active_account() and exists (
        select 1 from public.sector_members m
         where m.sector_id = p_sector
           and (m.user_id = auth.uid() or m.teacher_id = public.sector_teacher_id())); $$;

-- Professor (titular ou segundo) COM vínculo vigente neste setor.
create or replace function public.is_sector_teacher_member(p_sector uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.is_active_account()
         and public.sector_teacher_id() is not null
         and exists (select 1 from public.sector_members m
                      where m.sector_id = p_sector
                        and (m.teacher_id = public.sector_teacher_id()
                             or m.user_id = auth.uid())); $$;

revoke all on function public.is_active_account() from public, anon;
grant execute on function public.is_active_account() to authenticated;
revoke all on function public.is_sector_teacher_member(uuid) from public, anon;
grant execute on function public.is_sector_teacher_member(uuid) to authenticated;

-- 2) Políticas de leitura: ativa + vínculo vigente + teacher2_id -------
drop policy if exists institutions_select on public.institutions;
create policy institutions_select on public.institutions for select to authenticated
  using (public.is_active_account() and (public.is_admin() or exists (
    select 1 from public.sectors s where s.institution_id = institutions.id
      and public.is_sector_member(s.id))));

drop policy if exists sectors_select on public.sectors;
create policy sectors_select on public.sectors for select to authenticated
  using (public.is_active_account()
         and (public.is_admin() or public.is_sector_member(id)));

drop policy if exists sector_members_select on public.sector_members;
create policy sector_members_select on public.sector_members for select to authenticated
  using (public.is_active_account()
         and (public.is_admin() or public.is_sector_io(sector_id)
              or user_id = auth.uid() or teacher_id = public.sector_teacher_id()));

drop policy if exists sector_classes_select on public.sector_classes;
create policy sector_classes_select on public.sector_classes for select to authenticated
  using (public.is_sector_io(sector_id)
         or (public.is_sector_teacher_member(sector_id) and exists (
           select 1 from public.sector_ucs u
            where u.class_id = sector_classes.id
              and public.sector_teacher_id() in (u.teacher_id, u.teacher2_id))));

drop policy if exists sector_teachers_select on public.sector_teachers;
create policy sector_teachers_select on public.sector_teachers for select to authenticated
  using (public.is_active_account()
         and (public.is_admin() or user_id = auth.uid() or exists (
           select 1 from public.sector_members m
            where m.teacher_id = sector_teachers.id
              and public.is_sector_io(m.sector_id))));

drop policy if exists sector_ucs_select on public.sector_ucs;
create policy sector_ucs_select on public.sector_ucs for select to authenticated
  using (public.is_sector_io(sector_id)
         or (public.is_sector_teacher_member(sector_id)
             and public.sector_teacher_id() in (teacher_id, teacher2_id)));

drop policy if exists sector_lessons_select on public.sector_lessons;
create policy sector_lessons_select on public.sector_lessons for select to authenticated
  using (public.is_sector_io(sector_id)
         or (public.is_sector_teacher_member(sector_id) and (
           teacher_id = public.sector_teacher_id()
           or exists (select 1 from public.sector_ucs u
                       where u.id = sector_lessons.uc_id
                         and public.sector_teacher_id() in (u.teacher_id, u.teacher2_id)))));

-- 3) Cadastro do professor: I.O. não troca user_id/e-mail nem insere
--    professor já vinculado a uma conta. Vincular é só pelos caminhos
--    conferidos no servidor: link_account_to_sector() (I.O. escolhe uma
--    conta APROVADA da lista) e claim_sector_teacher() (a própria conta,
--    pelo e-mail da sessão). Administrador geral continua podendo.
create or replace function public.sector_teachers_identity_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if current_user <> 'authenticated' or public.is_admin() then
    return new;  -- SQL Editor, funções definer e admin: caminho legítimo
  end if;
  if tg_op = 'INSERT' and new.user_id is not null then
    raise exception 'Professor novo não nasce vinculado a uma conta. Cadastre nome e e-mail e vincule depois pela lista de contas aprovadas.';
  end if;
  if tg_op = 'UPDATE' then
    if new.user_id is distinct from old.user_id then
      raise exception 'A conta vinculada ao professor não pode ser trocada aqui. Use vincular/desvincular no setor.';
    end if;
    if lower(trim(new.email)) is distinct from lower(trim(old.email)) then
      raise exception 'O e-mail do professor não pode ser trocado aqui (é ele que liga a conta à regência). Fale com o administrador geral.';
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists sector_teachers_identity_guard on public.sector_teachers;
create trigger sector_teachers_identity_guard
  before insert or update on public.sector_teachers
  for each row execute function public.sector_teachers_identity_guard();

-- 4) Coerência entre setores (gravações via API, não-admin) ------------
-- Turma: plano de origem tem de ser do mesmo setor da turma.
create or replace function public.sector_classes_coherence_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if current_user <> 'authenticated' or public.is_admin() then return new; end if;
  if new.plan_id is not null and not exists (
       select 1 from public.course_plans p
        where p.id = new.plan_id and p.sector_id = new.sector_id) then
    raise exception 'O Plano de Curso escolhido é de outro setor.';
  end if;
  return new;
end;
$$;
drop trigger if exists sector_classes_coherence_guard on public.sector_classes;
create trigger sector_classes_coherence_guard
  before insert or update on public.sector_classes
  for each row execute function public.sector_classes_coherence_guard();

-- U.C.: setor = setor da turma; professores (titular e segundo) membros
-- do setor; U.C. do plano pertencente a plano do mesmo setor.
create or replace function public.sector_ucs_coherence_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare v_class_sector uuid;
begin
  if current_user <> 'authenticated' or public.is_admin() then return new; end if;
  select sector_id into v_class_sector from public.sector_classes where id = new.class_id;
  if v_class_sector is null then
    raise exception 'Turma não encontrada para esta U.C.';
  end if;
  if new.sector_id is null then new.sector_id := v_class_sector; end if;
  if new.sector_id is distinct from v_class_sector then
    raise exception 'A U.C. precisa ficar no mesmo setor da turma.';
  end if;
  if new.teacher_id is not null and not exists (
       select 1 from public.sector_members m
        where m.sector_id = new.sector_id and m.teacher_id = new.teacher_id) then
    raise exception 'O professor titular não é membro deste setor. Vincule-o ao setor antes de delegar.';
  end if;
  if new.teacher2_id is not null and not exists (
       select 1 from public.sector_members m
        where m.sector_id = new.sector_id and m.teacher_id = new.teacher2_id) then
    raise exception 'O segundo professor não é membro deste setor. Vincule-o ao setor antes de delegar.';
  end if;
  if new.plan_uc_id is not null and not exists (
       select 1 from public.plan_ucs pu
         join public.course_plans p on p.id = pu.plan_id
        where pu.id = new.plan_uc_id and p.sector_id = new.sector_id) then
    raise exception 'A U.C. do plano escolhida é de um plano de outro setor.';
  end if;
  return new;
end;
$$;
drop trigger if exists sector_ucs_coherence_guard on public.sector_ucs;
create trigger sector_ucs_coherence_guard
  before insert or update on public.sector_ucs
  for each row execute function public.sector_ucs_coherence_guard();

-- Aula/atividade: setor = setor da U.C. (ou, sem U.C., o professor da
-- atividade precisa ser membro do setor gravado).
create or replace function public.sector_lessons_coherence_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
declare v_uc_sector uuid;
begin
  if current_user <> 'authenticated' or public.is_admin() then return new; end if;
  if new.uc_id is not null then
    select sector_id into v_uc_sector from public.sector_ucs where id = new.uc_id;
    if v_uc_sector is null then
      raise exception 'U.C. não encontrada para esta aula.';
    end if;
    if new.sector_id is null then new.sector_id := v_uc_sector; end if;
    if new.sector_id is distinct from v_uc_sector then
      raise exception 'A aula precisa ficar no mesmo setor da U.C.';
    end if;
  elsif new.teacher_id is not null and new.sector_id is not null and not exists (
       select 1 from public.sector_members m
        where m.sector_id = new.sector_id and m.teacher_id = new.teacher_id) then
    raise exception 'O professor desta atividade não é membro deste setor.';
  end if;
  return new;
end;
$$;
drop trigger if exists sector_lessons_coherence_guard on public.sector_lessons;
create trigger sector_lessons_coherence_guard
  before insert or update on public.sector_lessons
  for each row execute function public.sector_lessons_coherence_guard();

-- Plano: módulo e U.C. do plano pertencem ao mesmo plano.
create or replace function public.plan_ucs_coherence_guard()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if current_user <> 'authenticated' or public.is_admin() then return new; end if;
  if new.module_id is not null and not exists (
       select 1 from public.plan_modules pm
        where pm.id = new.module_id and pm.plan_id = new.plan_id) then
    raise exception 'O módulo escolhido é de outro Plano de Curso.';
  end if;
  return new;
end;
$$;
drop trigger if exists plan_ucs_coherence_guard on public.plan_ucs;
create trigger plan_ucs_coherence_guard
  before insert or update on public.plan_ucs
  for each row execute function public.plan_ucs_coherence_guard();

-- 5) Evento único por setor (quando preenchido) -------------------------
-- Se falhar por duplicado, rode a conferência 0a, corrija e rode de novo
-- (o restante do arquivo é idempotente).
create unique index if not exists sector_classes_sector_evento_uidx
  on public.sector_classes (sector_id, lower(trim(evento)))
  where evento is not null and trim(evento) <> '';

-- =====================================================================
-- RISCOS / EFEITOS COLATERAIS (ler antes de rodar)
-- * Professor delegado mas SEM linha em sector_members (cadastro antigo
--   ou seed que não criou vínculo) deixa de ler a regência até o I.O.
--   vinculá-lo ao setor — é o comportamento pedido (desvinculado não lê),
--   mas confira a lista da conferência 0c antes.
-- * Trocar o e-mail de um professor passa a ser só do administrador
--   geral (a tela do I.O. já não editava e-mail; nada muda nela).
-- * Delegar U.C. a professor ainda não vinculado ao setor passa a ser
--   recusado no banco com mensagem clara (a tela já só oferece membros
--   do setor; a recusa protege contra API direta e cadastros cruzados).
-- * O índice de Evento pode falhar se já houver duplicado no setor.
-- * Nada aqui apaga dado nem muda a tela: só políticas, guardas e índice.
--
-- TESTES DEPOIS DE RODAR (contas de teste, nunca dados reais)
-- 1. Professor vinculado e ativo: Minha regência mostra as U.C.s dele,
--    inclusive onde ele é o SEGUNDO professor (teacher2_id).
-- 2. Desvincular esse professor do setor: Minha regência esvazia na hora
--    (recarregar a página), mesmo com U.C.s ainda delegadas a ele.
-- 3. Bloquear a conta (admin) e tentar ler via API com o token dela:
--    nenhuma linha das tabelas do setor.
-- 4. Como I.O., tentar via API: update sector_teachers set email=...
--    -> exceção; insert sector_teachers com user_id -> exceção;
--    insert sector_ucs com sector_id de outro setor -> exceção;
--    delegar a professor de outro setor -> exceção.
-- 5. Criar duas turmas com o mesmo Evento no setor -> erro de unicidade;
--    mesmo Evento em setores diferentes -> permitido.
-- 6. Fluxos normais intactos: cadastrar professor (nome+e-mail),
--    vincular conta aprovada, claim ao entrar, criar turma de plano,
--    dividir U.C. entre dois professores do setor, delegar pelo Mapa e
--    pelo mini calendário.
--
-- REVERSÃO (se algo quebrar): rode de novo, nesta ordem, os trechos de
-- políticas de supabase-instituicoes-setores.sql (passo 6) e
-- supabase-mapa-regencia.sql (passo 5), restaure sector_teacher_id() e
-- is_sector_member() das versões originais (fase1/instituições) e apague
-- os guardas/índice:
--   drop trigger if exists sector_teachers_identity_guard on public.sector_teachers;
--   drop trigger if exists sector_classes_coherence_guard on public.sector_classes;
--   drop trigger if exists sector_ucs_coherence_guard on public.sector_ucs;
--   drop trigger if exists sector_lessons_coherence_guard on public.sector_lessons;
--   drop trigger if exists plan_ucs_coherence_guard on public.plan_ucs;
--   drop index if exists public.sector_classes_sector_evento_uidx;
-- =====================================================================
