-- Auditoria das ações do administrador (redefinir senha / trocar e-mail).
-- Cole no SQL Editor do Supabase e clique em Run. Idempotente.
create table if not exists public.admin_audit_log (
  id bigint generated always as identity primary key,
  admin_id uuid,
  admin_email text,
  target_id uuid,
  target_email text,
  action text not null,
  detail text,
  created_at timestamptz not null default now()
);
alter table public.admin_audit_log enable row level security;
-- Ninguém lê/escreve pelo navegador: só a Edge Function (service_role) grava,
-- e você consulta aqui no painel do Supabase quando quiser.
drop policy if exists "sem acesso pelo app" on public.admin_audit_log;
create policy "sem acesso pelo app" on public.admin_audit_log
  for all to authenticated using (false) with check (false);
