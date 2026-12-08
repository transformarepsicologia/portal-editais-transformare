-- Leads 2.0: editais marcados como lead e registro da autorização do contato.
-- Só acrescenta (não altera nem apaga dados). Visível apenas para o ADM.
-- Onde rodar: Supabase > projeto "transformare-portal" > SQL Editor > colar tudo > Run.

create table if not exists public.leads_editais (
  edital_id bigint primary key,
  criado_em timestamptz not null default now()
);
alter table public.leads_editais enable row level security;
drop policy if exists "admin gerencia leads_editais" on public.leads_editais;
create policy "admin gerencia leads_editais" on public.leads_editais
  for all to authenticated using (is_admin()) with check (is_admin());

alter table public.prospectos_whatsapp add column if not exists autorizacao text check (autorizacao in ('pedida','aceitou','recusou'));
alter table public.prospectos_whatsapp add column if not exists autorizacao_em timestamptz;
alter table public.prospectos_whatsapp add column if not exists autorizacao_texto text;
