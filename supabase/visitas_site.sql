-- Visitas ao site (anônimas): uma linha por visita (aba aberta), com início, último sinal e origem.
-- Não guarda IP nem usuário. ADM e contas/aparelhos de teste não entram (filtro no site e aqui no banco).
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

-- Liga a abertura de edital à visita (para saber quais editais cada visita abriu).
alter table public.eventos_edital add column if not exists visita_id uuid;
create index if not exists eventos_edital_visita_idx on public.eventos_edital (visita_id);

-- Registra o início da visita e, a cada chamada, renova o "último sinal" (duração = ultimo_ping - inicio).
create or replace function public.registrar_visita(p_id uuid, p_aparelho text default null, p_origem text default null)
returns void
language plpgsql
security definer
set search_path to 'public'
as $$
begin
  if p_id is null then return; end if;
  if public.is_admin() then
    delete from public.visitas_site where id = p_id;   -- ADM não entra na contagem
    return;
  end if;
  if auth.uid() is not null and exists (select 1 from public.usuarios_perfil where id = auth.uid() and coalesce(teste, false)) then
    delete from public.visitas_site where id = p_id;   -- descobriu depois que é teste: apaga a visita
    return;
  end if;
  insert into public.visitas_site (id, aparelho, origem, logado)
  values (p_id, left(p_aparelho, 20), left(p_origem, 60), auth.uid() is not null)
  on conflict (id) do update set
    ultimo_ping = case when public.visitas_site.inicio > now() - interval '12 hours' then now() else public.visitas_site.ultimo_ping end,
    logado = public.visitas_site.logado or excluded.logado;
end $$;
revoke all on function public.registrar_visita(uuid, text, text) from public;
grant execute on function public.registrar_visita(uuid, text, text) to anon, authenticated;
