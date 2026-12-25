-- ADM só é reconhecido se o login passou pelo código do aplicativo (aal2).
-- Já aplicado no Supabase em 25/12/2026.
create or replace function public.is_admin() returns boolean
language sql stable set search_path to '' as $$
  select (coalesce(auth.jwt() ->> 'email', '') = 'transformarepsicologia1@gmail.com'
          and coalesce(auth.jwt() ->> 'aal', '') = 'aal2')
      or coalesce(auth.jwt() ->> 'role', '') = 'service_role'
$$;

-- DESFAZER (volta a aceitar só e-mail + senha):
-- create or replace function public.is_admin() returns boolean
-- language sql stable set search_path to '' as $$
--   select coalesce(auth.jwt() ->> 'email', '') = 'transformarepsicologia1@gmail.com'
--       or coalesce(auth.jwt() ->> 'role', '') = 'service_role'
-- $$;
