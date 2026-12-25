-- Trava: o usuário só pode trocar o CNPJ do cadastro a cada 30 dias.
-- Já aplicado no Supabase em 25/12/2026. ADM e serviços internos podem corrigir a qualquer momento.
-- Primeiro preenchimento não inicia a contagem; trocar um CNPJ já salvo, sim.
alter table public.usuarios_perfil add column if not exists cnpj_alterado_em timestamptz;

create or replace function public.limitar_troca_cnpj() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare
  v_old text := regexp_replace(coalesce(old.cnpj, ''), '\D', '', 'g');
  v_new text := regexp_replace(coalesce(new.cnpj, ''), '\D', '', 'g');
begin
  if coalesce(auth.role(), 'service_role') = 'service_role' or public.is_admin() then
    return new;
  end if;
  new.cnpj_alterado_em := old.cnpj_alterado_em;
  if v_new is distinct from v_old then
    if v_old <> '' and old.cnpj_alterado_em is not null and old.cnpj_alterado_em > now() - interval '30 days' then
      raise exception 'O CNPJ só pode ser alterado a cada 30 dias. Fale com a equipe se precisar corrigir.' using errcode = 'P0001';
    end if;
    if v_old <> '' then new.cnpj_alterado_em := now(); end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_limitar_troca_cnpj on public.usuarios_perfil;
create trigger trg_limitar_troca_cnpj before update on public.usuarios_perfil
  for each row execute function public.limitar_troca_cnpj();

-- DESFAZER:
-- drop trigger if exists trg_limitar_troca_cnpj on public.usuarios_perfil;
-- drop function if exists public.limitar_troca_cnpj();
