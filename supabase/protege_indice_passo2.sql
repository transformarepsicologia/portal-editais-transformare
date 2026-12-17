-- PASSO 2 (fecha a porta). Rodar SÓ depois do site novo no ar por pelo menos 1 dia.
drop policy "leitura publica de editais" on public.editais;
create policy "admin le editais" on public.editais for select using (public.is_admin());
-- Para desfazer:
--   drop policy "admin le editais" on public.editais;
--   create policy "leitura publica de editais" on public.editais for select using (true);
