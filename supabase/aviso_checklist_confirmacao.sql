-- Mudou o checklist: o aviso aos usuários só sai depois que o ADM confirmar.
create table if not exists public.avisos_checklist_pendentes (
  edital_id bigint primary key references public.editais(id) on delete cascade,
  criado_em timestamptz not null default now()
);
alter table public.avisos_checklist_pendentes enable row level security;

create or replace function public.remap_checklist_edital()
returns trigger language plpgsql security definer set search_path to 'public' as $f$
declare
  cid bigint := 900000 + new.id;
  o text[] := coalesce(old.documentos, '{}');
  r record;
begin
  begin
    if cardinality(o) = 0 then return new; end if;
    -- quem já marcou ou acompanha continua vendo a lista de antes até escolher atualizar
    update checklist_docs c set lista_base = o
     where c.edital_id = cid and c.lista_base is null
       and exists (select 1 from jsonb_each(coalesce(c.marcados, '{}'::jsonb)) e where e.value is distinct from 'false'::jsonb);
    for r in select id from usuarios_perfil where documentos->'docsPessoais' ? cid::text loop
      insert into checklist_docs(user_id, edital_id, marcados, lista_base, atualizado_em) values (r.id, cid, '{}'::jsonb, o, now())
      on conflict (user_id, edital_id) do update set lista_base = coalesce(checklist_docs.lista_base, excluded.lista_base);
    end loop;
    insert into checklist_docs(user_id, edital_id, marcados, lista_base, atualizado_em)
    select u.user_id, cid, '{}'::jsonb, o, now() from (
      select a.user_id from atividade_usuario a where cid = any(a.favoritos_ids)
      union select c.user_id from acompanhamento_editais c where c.edital_key = cid::text and c.etapa <> 'arq'
      union select dd.user_id from aderentes_dispensados dd where dd.edital_key = cid::text and dd.estado = 'i'
    ) u join usuarios_perfil p on p.id = u.user_id and p.plano = 'essencial'
    on conflict (user_id, edital_id) do update set lista_base = coalesce(checklist_docs.lista_base, excluded.lista_base);
    -- só mudou a ordem ou o nome de itens (confirmado pelo ADM): não há o que avisar
    declare
      ant text[]; nov text[]; m record;
    begin
      select coalesce(array_agg(lower(btrim(regexp_replace(normalize(x), '\s+', ' ', 'g')))), '{}') into ant from unnest(o) x;
      select coalesce(array_agg(lower(btrim(regexp_replace(normalize(x), '\s+', ' ', 'g')))), '{}') into nov from unnest(coalesce(new.documentos, '{}')) x;
      for m in select de, para from checklist_renomeacoes where edital_id = new.id order by id loop
        if m.de = any(ant) and not (m.de = any(nov)) and m.para = any(nov) then ant := array_replace(ant, m.de, m.para); end if;
      end loop;
      if (select array_agg(k order by k) from unnest(ant) k) is distinct from (select array_agg(k order by k) from unnest(nov) k) then
        insert into avisos_checklist_pendentes(edital_id) values (new.id) on conflict (edital_id) do nothing;
      end if;
    end;
  exception when others then
    raise warning 'checklist: falha ao guardar a lista anterior no edital %: %', new.id, sqlerrm;
  end;
  return new;
end $f$;

-- quem seria avisado (mesma regra de antes)
create or replace function public._alvo_aviso_checklist(p_edital bigint)
returns table(user_id uuid, origem text) language sql stable security definer set search_path to 'public' as $f$
  select z.user_id, z.origem from (
    select distinct on (u.user_id) u.user_id, u.origem from (
      select a.user_id, 'favorito'::text origem, 2 pri from atividade_usuario a where (900000+p_edital) = any(a.favoritos_ids)
      union all select c.user_id, 'andamento', 1 from acompanhamento_editais c where c.edital_key = (900000+p_edital)::text and c.etapa <> 'arq'
      union all select d.user_id, 'interesse', 3 from aderentes_dispensados d where d.edital_key = (900000+p_edital)::text and d.estado = 'i'
      union all select k.user_id, 'andamento', 1 from checklist_docs k where k.edital_id = 900000+p_edital
        and exists (select 1 from jsonb_each(coalesce(k.marcados, '{}'::jsonb)) e where e.value is distinct from 'false'::jsonb)
    ) u order by u.user_id, u.pri
  ) z join usuarios_perfil p on p.id = z.user_id and p.plano = 'essencial'
  where not exists (select 1 from favoritos_novidades f where f.user_id = z.user_id and f.edital_id = p_edital and f.tipo = 'documentos'
                    and coalesce(f.lida, false) = false and f.criado_em > now() - interval '1 day')
$f$;

create or replace function public.aviso_checklist_info(p_edital bigint)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
begin
  if not is_admin() then raise exception 'somente o administrador'; end if;
  return jsonb_build_object(
    'pendente', exists(select 1 from avisos_checklist_pendentes where edital_id = p_edital),
    'pessoas', (select count(*) from _alvo_aviso_checklist(p_edital)));
end $f$;

create or replace function public.responder_aviso_checklist(p_edital bigint, p_avisar boolean)
returns integer language plpgsql security definer set search_path to 'public' as $f$
declare e record; r record; ids uuid[]; tok text; msg text;
begin
  if not is_admin() then raise exception 'somente o administrador'; end if;
  delete from avisos_checklist_pendentes where edital_id = p_edital;
  if not found or not p_avisar then return 0; end if;
  select * into e from editais where id = p_edital;
  with ins as (
    insert into favoritos_novidades(user_id, edital_id, tipo, texto, origem)
    select a.user_id, p_edital, 'documentos',
           'A lista de documentos (checklist) foi atualizada. Abra o edital e escolha se quer atualizar o seu checklist; talvez seja preciso anexar algum documento novamente.', a.origem
    from _alvo_aviso_checklist(p_edital) a returning user_id
  )
  select array_agg(user_id) into ids from ins;
  if ids is null then return 0; end if;
  for r in select id, nome from usuarios_perfil where id = any(ids) and whatsapp_avisos is distinct from false and nullif(btrim(coalesce(whatsapp, '')), '') is not null loop
    msg := (case when nullif(split_part(btrim(coalesce(r.nome, '')), ' ', 1), '') is not null then 'Olá, ' || split_part(btrim(r.nome), ' ', 1) || '! ' else 'Olá! ' end)
      || 'Aqui é da Transformare 👋' || E'\n\n'
      || 'O checklist de documentos de um edital que você acompanha foi atualizado:' || E'\n\n'
      || '*' || coalesce(e.edital, '') || '*' || E'\n'
      || 'Órgão: ' || coalesce(e.orgao, '') || ' — ' || case when nullif(e.cidade, '') is not null then e.cidade || '/' else '' end || coalesce(e.uf, '') || E'\n\n'
      || 'Abra o edital e escolha se quer atualizar o seu checklist. Você continua vendo a sua lista de antes, com as suas marcações, até decidir. Talvez seja preciso anexar algum documento novamente.' || E'\n'
      || '👉 https://radartransformare.com.br/?e=' || e.id || E'\n\n'
      || 'Para parar de receber estes avisos, é só responder PARAR.';
    insert into fila_whatsapp(user_id, tipo, edital_ids, mensagem, status) values (r.id, 'pro', array[p_edital]::bigint[], msg, 'pendente');
  end loop;
  select valor into tok from alertas_email_config where chave = 'token';
  if tok is not null then
    perform net.http_post(url := 'https://cjtcfpiohhnvtqfktbsv.supabase.co/functions/v1/enviar-novidades-favoritos',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-alertas-token', tok), body := '{}'::jsonb);
  end if;
  return cardinality(ids);
end $f$;

revoke all on function public._alvo_aviso_checklist(bigint) from public, anon, authenticated;
revoke all on function public.aviso_checklist_info(bigint) from public, anon;
revoke all on function public.responder_aviso_checklist(bigint, boolean) from public, anon;
grant execute on function public.aviso_checklist_info(bigint) to authenticated;
grant execute on function public.responder_aviso_checklist(bigint, boolean) to authenticated;
