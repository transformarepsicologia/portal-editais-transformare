-- Convênios, passo 1: tabelas, regra de acesso e pasta de logos. Começa VAZIO (sem dados fictícios).
-- Para desfazer: drop table public.convenios_internos, public.convenios, public.convenios_config cascade;
--                drop function public.acesso_convenios(); e apagar o bucket 'convenios-logos'.

-- 1) Interruptor de liberação. false = só ADM e contas teste Pro. true = todas as contas Pro.
create table if not exists public.convenios_config (
  id int primary key default 1 check (id = 1),
  liberado_para_pro boolean not null default false,
  atualizado_em timestamptz not null default now()
);
insert into public.convenios_config (id) values (1) on conflict do nothing;

-- 2) Quem pode ver convênios
create or replace function public.acesso_convenios()
returns boolean language sql stable security definer set search_path to ''
as $$
  select coalesce(public.is_admin(), false)
      or exists (
        select 1 from public.usuarios_perfil u
        where u.id = auth.uid() and u.plano = 'essencial'
          and ( coalesce(u.teste, false)
                or coalesce((select c.liberado_para_pro from public.convenios_config c where c.id = 1), false) )
      )
$$;
revoke all on function public.acesso_convenios() from public, anon;
grant execute on function public.acesso_convenios() to authenticated;

-- 3) Convênios
create table if not exists public.convenios (
  id bigint generated always as identity primary key,
  titulo text not null check (length(btrim(titulo)) > 0),
  instituicao text not null check (length(btrim(instituicao)) > 0),
  categoria text not null check (categoria in ('publico','suplementar','privada')),
  tipo_instituicao text not null check (tipo_instituicao in ('operadora','unimed','autogestao','seguradora','caixa_assistencia','sistema_s','hospital_privado','clinica_rede','orgao_publico','outro')),
  profissoes text[] not null check (cardinality(profissoes) > 0),
  quem_pode text not null check (quem_pode in ('pf','pj','ambos','nao_informado')),
  modalidade text not null check (modalidade in ('presencial','online','hibrido','nao_informado')),
  abrangencia text not null check (abrangencia in ('nacional','estadual','municipal','regional')),
  ufs text[] not null default '{}',
  cidades text[] not null default '{}',
  situacao text not null default 'mapeada' check (situacao in ('mapeada','canal_identificado','aberto','suspenso','encerrado')),
  numero_processo text,
  publicacao date,
  inscricao_inicio date,
  inscricao_fim date,
  prazo_indeterminado boolean not null default false,
  descricao text,
  requisitos text,
  documentos text[] not null default '{}',
  remuneracao text,
  valor_sessao text,
  observacoes text,
  url_oficial text not null check (url_oficial ~* '^https?://'),
  url_inscricao text check (url_inscricao is null or url_inscricao ~* '^https?://'),
  verificado_em date not null,
  verificado_por text,
  obs_verificacao text,
  parceiro boolean not null default false,
  logo_autorizada boolean not null default false,
  logo_path text,
  indice smallint check (indice between 1 and 5),
  publicado boolean not null default false,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  criado_por uuid default auth.uid(),
  atualizado_por uuid,
  constraint convenios_logo_so_parceiro check (logo_path is null or (parceiro and logo_autorizada)),
  constraint convenios_ufs_validas check (ufs <@ array['AC','AL','AP','AM','BA','CE','DF','ES','GO','MA','MT','MS','MG','PA','PB','PR','PE','PI','RJ','RN','RS','RO','RR','SC','SP','SE','TO']::text[]),
  constraint convenios_uf_obrigatoria check (abrangencia = 'nacional' or cardinality(ufs) > 0),
  constraint convenios_inscricao_ordem check (inscricao_fim is null or inscricao_inicio is null or inscricao_fim >= inscricao_inicio)
);
create index if not exists convenios_publicado_situacao_idx on public.convenios (publicado, situacao);
create index if not exists convenios_categoria_idx on public.convenios (categoria);

create or replace function public.convenios_toque() returns trigger
language plpgsql set search_path to '' as $$
begin new.atualizado_em := now(); new.atualizado_por := auth.uid(); return new; end $$;
drop trigger if exists convenios_toque on public.convenios;
create trigger convenios_toque before update on public.convenios
  for each row execute function public.convenios_toque();

-- 4) Anotações internas da Transformare (só ADM; nunca vão para o usuário)
create table if not exists public.convenios_internos (
  convenio_id bigint primary key references public.convenios(id) on delete cascade,
  retorno_financeiro text,
  criterios_entrada text,
  complexidade_documental text,
  prioridade text check (prioridade in ('alta','media','baixa')),
  anotacoes text,
  atualizado_em timestamptz not null default now()
);

-- 5) Regras de acesso (RLS)
alter table public.convenios_config enable row level security;
alter table public.convenios enable row level security;
alter table public.convenios_internos enable row level security;
revoke all on public.convenios_config, public.convenios, public.convenios_internos from anon;

drop policy if exists "admin gerencia config convenios" on public.convenios_config;
create policy "admin gerencia config convenios" on public.convenios_config
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "le convenios" on public.convenios;
create policy "le convenios" on public.convenios for select to authenticated
  using (public.is_admin() or (publicado and situacao <> 'mapeada' and (select public.acesso_convenios())));
drop policy if exists "admin cria convenios" on public.convenios;
create policy "admin cria convenios" on public.convenios for insert to authenticated with check (public.is_admin());
drop policy if exists "admin edita convenios" on public.convenios;
create policy "admin edita convenios" on public.convenios for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin exclui convenios" on public.convenios;
create policy "admin exclui convenios" on public.convenios for delete to authenticated using (public.is_admin());

drop policy if exists "admin gerencia internos convenios" on public.convenios_internos;
create policy "admin gerencia internos convenios" on public.convenios_internos
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- 6) Pasta de logos (só parceiro com autorização por escrito; só ADM grava)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('convenios-logos', 'convenios-logos', true, 524288, array['image/png','image/jpeg','image/webp'])
on conflict (id) do nothing;
drop policy if exists "admin grava logos convenios" on storage.objects;
create policy "admin grava logos convenios" on storage.objects for insert to authenticated
  with check (bucket_id = 'convenios-logos' and public.is_admin());
drop policy if exists "admin troca logos convenios" on storage.objects;
create policy "admin troca logos convenios" on storage.objects for update to authenticated
  using (bucket_id = 'convenios-logos' and public.is_admin()) with check (bucket_id = 'convenios-logos' and public.is_admin());
drop policy if exists "admin apaga logos convenios" on storage.objects;
create policy "admin apaga logos convenios" on storage.objects for delete to authenticated
  using (bucket_id = 'convenios-logos' and public.is_admin());
