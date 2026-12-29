-- Registro da migration avisos_documentos_enviados: controla quais avisos de vencimento de documentos o ADM já tratou
create table if not exists public.avisos_documentos_enviados (
  user_id uuid not null,
  chave text not null,
  vencimento date not null,
  acao text not null default 'enviado' check (acao in ('enviado','ignorado')),
  criado_em timestamptz not null default now(),
  primary key (user_id, chave, vencimento)
);
alter table public.avisos_documentos_enviados enable row level security;
create policy "admin gerencia avisos documentos" on public.avisos_documentos_enviados for all to authenticated using (public.is_admin()) with check (public.is_admin());
revoke all on public.avisos_documentos_enviados from anon;
