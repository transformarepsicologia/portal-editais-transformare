-- Dashboard do ADM + registro anônimo de visitas (tempo de uso).
-- Visitas anônimas ao site (sem ligar a ninguém): uma linha por visita, com início e último sinal de vida.
create table if not exists public.visitas_site (
  id uuid primary key,
  inicio timestamptz not null default now(),
  ultimo_ping timestamptz not null default now(),
  aparelho text,
  origem text,
  logado boolean not null default false
);
create index if not exists visitas_site_inicio_idx on public.visitas_site (inicio);
alter table public.visitas_site enable row level security;
drop policy if exists "admin le visitas" on public.visitas_site;
create policy "admin le visitas" on public.visitas_site for select using (public.is_admin());

-- O site chama a cada minuto enquanto a aba está aberta. ADM e contas de teste não contam.
create or replace function public.registrar_visita(p_id uuid, p_aparelho text default null, p_origem text default null)
returns void
language plpgsql
security definer
set search_path to ''
as $$
declare v_teste boolean := false;
begin
  if p_id is null then return; end if;
  if auth.uid() is not null then
    select coalesce(teste, false) into v_teste from public.usuarios_perfil where id = auth.uid();
  end if;
  if public.is_admin() or coalesce(v_teste, false) then
    delete from public.visitas_site where id = p_id;
    return;
  end if;
  insert into public.visitas_site (id, aparelho, origem, logado)
  values (p_id, left(p_aparelho, 20), left(p_origem, 40), auth.uid() is not null)
  on conflict (id) do update
    set ultimo_ping = now(),
        logado = public.visitas_site.logado or excluded.logado
    where public.visitas_site.inicio > now() - interval '12 hours';
end;
$$;
revoke all on function public.registrar_visita(uuid, text, text) from public;
grant execute on function public.registrar_visita(uuid, text, text) to anon, authenticated;

-- Números do Dashboard do ADM, num único JSON. Só o ADM consegue chamar.
create or replace function public.admin_dashboard(p_dias integer default 14)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $$
declare
  d integer := greatest(1, least(coalesce(p_dias, 14), 90));
  desde timestamptz := date_trunc('day', now() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo' - make_interval(days => d - 1);
  r jsonb;
begin
  if not public.is_admin() then
    raise exception 'acesso restrito ao ADM';
  end if;

  with dias as (
    select (g)::date as dia
    from generate_series((now() at time zone 'America/Sao_Paulo')::date - (d - 1), (now() at time zone 'America/Sao_Paulo')::date, interval '1 day') g
  ),
  vis as (
    select (inicio at time zone 'America/Sao_Paulo')::date dia, extract(epoch from (ultimo_ping - inicio)) / 60.0 minutos, aparelho, origem, logado
    from public.visitas_site where inicio >= desde
  )
  select jsonb_build_object(
    'gerado_em', now(),
    'dias', d,
    'editais', jsonb_build_object(
      'por_situacao', (select coalesce(jsonb_object_agg(s, n), '{}'::jsonb) from (select coalesce(situacao, 'Sem situação') s, count(*) n from public.editais group by 1) x),
      'total', (select count(*) from public.editais),
      'ultimo_criado', (select max(criado_em) from public.editais),
      'novos_24h', (select count(*) from public.editais where criado_em >= now() - interval '24 hours'),
      'encerram_7d', (select count(*) from public.editais where prazo between current_date and current_date + 7 and situacao in ('Aberto','Próximo do encerramento','Retificado'))
    ),
    'credenciamentos', jsonb_build_object(
      'pendentes', (select count(*) from public.credenciamentos_pendentes where status = 'pendente'),
      'novos_24h', (select count(*) from public.credenciamentos_pendentes where criado_em >= now() - interval '24 hours'),
      'ultimo_criado', (select max(criado_em) from public.credenciamentos_pendentes)
    ),
    'pregoes', jsonb_build_object(
      'monitores_ativos', (select count(*) from public.monitor_pregoes where ativo),
      'abertos', (select count(distinct numero_controle) from public.pregoes_monitorados where prazo > now()),
      'total', (select count(distinct numero_controle) from public.pregoes_monitorados),
      'novos_24h', (select count(distinct numero_controle) from public.pregoes_monitorados where criado_em >= now() - interval '24 hours'),
      'ultimo_criado', (select max(criado_em) from public.pregoes_monitorados),
      'por_monitor', (select coalesce(jsonb_agg(jsonb_build_object('nome', m.nome, 'abertos', (select count(*) from public.pregoes_monitorados p where p.monitor_id = m.id and p.prazo > now()), 'ultimo', (select max(criado_em) from public.pregoes_monitorados p where p.monitor_id = m.id)) order by m.id), '[]'::jsonb) from public.monitor_pregoes m where m.ativo)
    ),
    'usuarios', jsonb_build_object(
      'total', (select count(*) from public.usuarios_perfil where not coalesce(teste, false)),
      'pro', (select count(*) from public.usuarios_perfil where not coalesce(teste, false) and plano = 'essencial'),
      'novos_24h', (select count(*) from public.usuarios_perfil where not coalesce(teste, false) and criado_em >= now() - interval '24 hours'),
      'ativos_7d', (select count(*) from public.atividade_usuario a join public.usuarios_perfil u on u.id = a.user_id where not coalesce(u.teste, false) and a.ultimo_acesso >= now() - interval '7 days')
    ),
    'buscas', (
      select coalesce(jsonb_object_agg(fonte, info), '{}'::jsonb) from (
        select f.fonte, jsonb_build_object(
          'ultima', (select max(executado_em) from public.buscas_log b where b.fonte = f.fonte),
          'ultima_ok', (select max(executado_em) from public.buscas_log b where b.fonte = f.fonte and b.status = 'ok'),
          'ultimo_status', (select status from public.buscas_log b where b.fonte = f.fonte order by executado_em desc limit 1),
          'ultimo_detalhe', (select left(detalhe::text, 400) from public.buscas_log b where b.fonte = f.fonte order by executado_em desc limit 1),
          'ok_24h', (select count(*) from public.buscas_log b where b.fonte = f.fonte and b.status = 'ok' and executado_em >= now() - interval '24 hours'),
          'instavel_24h', (select count(*) from public.buscas_log b where b.fonte = f.fonte and b.status = 'instavel' and executado_em >= now() - interval '24 hours'),
          'indisponivel_24h', (select count(*) from public.buscas_log b where b.fonte = f.fonte and b.status = 'indisponivel' and executado_em >= now() - interval '24 hours')
        ) info
        from (select distinct fonte from public.buscas_log where executado_em >= now() - interval '7 days') f
      ) y
    ),
    'rotinas', jsonb_build_object(
      'execucoes_24h', (select count(*) from cron.job_run_details where start_time >= now() - interval '24 hours'),
      'falhas_24h', (select count(*) from cron.job_run_details where start_time >= now() - interval '24 hours' and status <> 'succeeded'),
      'falhas', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select j.jobname, count(*) n, max(dr.start_time) ultima from cron.job_run_details dr join cron.job j using (jobid) where dr.start_time >= now() - interval '24 hours' and dr.status <> 'succeeded' group by j.jobname) x)
    ),
    'visitas', jsonb_build_object(
      'hoje', (select count(*) from vis where dia = (now() at time zone 'America/Sao_Paulo')::date),
      'periodo', (select count(*) from vis),
      'minutos_total', (select round(coalesce(sum(minutos), 0)::numeric, 1) from vis),
      'minutos_medio', (select round(coalesce(avg(minutos), 0)::numeric, 1) from vis),
      'logados', (select count(*) from vis where logado),
      'por_aparelho', (select coalesce(jsonb_object_agg(a, n), '{}'::jsonb) from (select coalesce(aparelho, '?') a, count(*) n from vis group by 1) x),
      'por_origem', (select coalesce(jsonb_object_agg(o, n), '{}'::jsonb) from (select coalesce(origem, 'direto') o, count(*) n from vis group by 1) x),
      'desde', (select min(inicio) from public.visitas_site)
    ),
    'serie', (
      select jsonb_agg(jsonb_build_object(
        'dia', to_char(dd.dia, 'YYYY-MM-DD'),
        'editais', (select count(*) from public.editais e where (e.criado_em at time zone 'America/Sao_Paulo')::date = dd.dia),
        'credenciamentos', (select count(*) from public.credenciamentos_pendentes c where (c.criado_em at time zone 'America/Sao_Paulo')::date = dd.dia),
        'pregoes', (select count(distinct numero_controle) from public.pregoes_monitorados p where (p.criado_em at time zone 'America/Sao_Paulo')::date = dd.dia),
        'usuarios', (select count(*) from public.usuarios_perfil u where not coalesce(u.teste, false) and (u.criado_em at time zone 'America/Sao_Paulo')::date = dd.dia),
        'visitas', (select count(*) from vis where vis.dia = dd.dia),
        'minutos', (select round(coalesce(sum(minutos), 0)::numeric, 1) from vis where vis.dia = dd.dia),
        'aberturas', (select count(*) from public.eventos_edital ev where ev.tipo = 'abrir' and (ev.criado_em at time zone 'America/Sao_Paulo')::date = dd.dia),
        'buscas_ok', (select count(*) from public.buscas_log b where b.status = 'ok' and (b.executado_em at time zone 'America/Sao_Paulo')::date = dd.dia),
        'buscas_falha', (select count(*) from public.buscas_log b where b.status <> 'ok' and (b.executado_em at time zone 'America/Sao_Paulo')::date = dd.dia)
      ) order by dd.dia) from dias dd
    )
  ) into r;
  return r;
end;
$$;
revoke all on function public.admin_dashboard(integer) from public, anon;
grant execute on function public.admin_dashboard(integer) to authenticated;

-- Painel "Últimas 24 horas" do Dashboard (janela móvel de 24 h). Só o ADM consegue chamar.
-- (A definição completa está na migração admin_dashboard_24h aplicada no Supabase.)
