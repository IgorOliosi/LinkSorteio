-- Atualiza a lista de areas do sorteio (inclui Produtos Digitais, UX e PM).
-- Cole no SQL Editor do Supabase e clique em Run. Pode rodar mais de uma vez.
update public.settings
set value = '["Call Center","Super Atendimento","Emissão","Faturamento","Sinistros","BackOffice","Performance & Qualidade","Produtos Digitais","UX","PM"]'::jsonb
where key = 'areas';
