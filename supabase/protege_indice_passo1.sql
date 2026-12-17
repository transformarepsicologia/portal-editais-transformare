-- PASSO 1 (só acrescenta; o site atual continua funcionando igual).
-- Vitrine pública dos editais: nota, pontos de destaque e perguntas só para Pro/ADM.
create or replace function public.acesso_pro() returns boolean
language sql stable security definer set search_path to '' as $$
  select coalesce(public.is_admin(), false)
      or exists (select 1 from public.usuarios_perfil u where u.id = auth.uid() and u.plano = 'essencial')
$$;
revoke all on function public.acesso_pro() from public;
grant execute on function public.acesso_pro() to anon, authenticated, service_role;

-- A vitrine lê a tabela com os direitos do dono (de propósito) e filtra o que cada um pode ver.
-- Coluna nova criada em "editais" precisa ser acrescentada aqui para aparecer no site.
create or replace view public.editais_publicos with (security_barrier = true) as
select
  e.id, e.edital, e.tipo, e.orgao, e.objeto, e.cidade, e.uf, e.situacao, e.profissoes, e.modalidade, e.abrangencia,
  e.prazo, e.publicacao,
  case when a.pro then e.indice end as indice,
  e.valor_atendimento, e.valor_mensal, e.valor_hora, e.volume_estimado, e.valor_maximo, e.requisitos,
  case when a.pro then e.pontos_positivos end as pontos_positivos,
  case when a.pro then e.pontos_atencao end as pontos_atencao,
  e.documentos, e.movimentacoes, e.url_oficial, e.url_edital, e.url_pncp, e.url_inscricao,
  e.origem_pendente_id, e.criado_em, e.origem_diario_id, e.remuneracao, e.aceita_contratacao, e.escolaridade_minima,
  e.experiencia_minima_anos, e.prazo_confirmado, e.hora_publicacao, e.abertura, e.email_inscricao, e.deslocamento,
  case when a.adm then e.problema_descricao end as problema_descricao,
  case when a.adm then e.problema_em end as problema_em,
  case when a.adm then e.problema_por end as problema_por,
  e.atualizacao_pncp, e.atualizacao_pncp_em, e.numero_pncp, e.links_docs, e.prazo_indeterminado,
  case when a.pro then e.perguntas_aderencia end as perguntas_aderencia,
  e.publicado_auto,
  (e.indice is not null) as tem_indice
from public.editais e
cross join (select public.acesso_pro() as pro, coalesce(public.is_admin(), false) as adm) a
-- edital com problema marcado pelo analista não aparece; pendência da auditoria não esconde
where a.adm or coalesce(e.problema_descricao, '') = '' or coalesce(e.problema_por, '') ~ '^Claude \(auditoria';

-- Somente leitura: sem isto, a vitrine permitiria gravar ou apagar editais por fora das regras.
revoke all on public.editais_publicos from public, anon, authenticated;
grant select on public.editais_publicos to anon, authenticated, service_role;
