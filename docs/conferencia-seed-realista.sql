-- Conferência (só leitura) do seed realista no setor Energia e Automação
select 'professores_seed' as item, count(*) as total from public.sector_teachers where email like '%@exemplo.local'
union all select 'turmas_seed', count(*) from public.sector_classes where evento in ('104582','104601','104633','104647','205118','205204','306412','306455','306489','407731','508902','508917','104590','104655')
union all select 'aulas_seed', count(*) from public.sector_lessons l join public.sector_teachers t on t.id = l.teacher_id where t.email like '%@exemplo.local'
union all select 'vinculos_seed', count(*) from public.sector_members m join public.sector_teachers t on t.id = m.teacher_id where t.email like '%@exemplo.local';
-- Esperado: 14 professores, 14 turmas, 397 aulas, 14 vínculos.
