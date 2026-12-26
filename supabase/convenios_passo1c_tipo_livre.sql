-- Convênios, passo 1c: o tipo de instituição passa a ser texto livre (até 80 caracteres), digitado pelo ADM.
-- A categoria principal continua travada nas 3 opções.
alter table public.convenios drop constraint if exists convenios_tipo_instituicao_check;
alter table public.convenios add constraint convenios_tipo_instituicao_texto check (length(btrim(tipo_instituicao)) > 0 and length(tipo_instituicao) <= 80);
