-- Registro da migration convenios_lista_profissoes_aberta
alter table public.convenios add column if not exists profissoes_lista_aberta boolean not null default false;
