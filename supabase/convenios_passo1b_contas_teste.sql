-- Convênios, passo 1b: toda conta marcada como teste enxerga (Pro ou não).
-- Depois da liberação geral (convenios_config.liberado_para_pro = true), passam a enxergar também todas as contas Pro.
create or replace function public.acesso_convenios()
returns boolean language sql stable security definer set search_path to ''
as $$
  select coalesce(public.is_admin(), false)
      or exists (
        select 1 from public.usuarios_perfil u
        where u.id = auth.uid()
          and ( coalesce(u.teste, false)
                or (u.plano = 'essencial'
                    and coalesce((select c.liberado_para_pro from public.convenios_config c where c.id = 1), false)) )
      )
$$;
revoke all on function public.acesso_convenios() from public, anon;
grant execute on function public.acesso_convenios() to authenticated;
