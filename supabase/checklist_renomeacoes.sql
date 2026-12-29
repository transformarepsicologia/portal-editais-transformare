-- Ajuste de nome de um item: é o mesmo documento (o que o usuário marcou e os modelos acompanham).
create table if not exists public.checklist_renomeacoes (
  id bigserial primary key,
  edital_id bigint not null references public.editais(id) on delete cascade,
  de text not null, para text not null,
  criado_em timestamptz not null default now(),
  unique (edital_id, de, para)
);
alter table public.checklist_renomeacoes enable row level security;
drop policy if exists renomeacoes_leitura on public.checklist_renomeacoes;
create policy renomeacoes_leitura on public.checklist_renomeacoes for select to anon, authenticated using (true);
grant select on public.checklist_renomeacoes to anon, authenticated;

create or replace function public.registrar_renomeacoes_checklist(p_edital bigint, p_pares jsonb)
returns void language plpgsql security definer set search_path to 'public' as $f$
declare p jsonb; d text; n text;
begin
  if not is_admin() then raise exception 'somente o administrador'; end if;
  for p in select * from jsonb_array_elements(p_pares) loop
    d := p->>0; n := p->>1;
    if d is null or n is null or d = n then continue; end if;
    insert into checklist_renomeacoes(edital_id, de, para) values (p_edital, d, n) on conflict do nothing;
    update modelos_documentos set item_chave = n where edital_id = p_edital and item_chave = d;
    update editais set links_docs = (links_docs - d) || jsonb_build_object(n, links_docs->d) where id = p_edital and links_docs ? d;
  end loop;
end $f$;
revoke all on function public.registrar_renomeacoes_checklist(bigint, jsonb) from public, anon;
grant execute on function public.registrar_renomeacoes_checklist(bigint, jsonb) to authenticated;
