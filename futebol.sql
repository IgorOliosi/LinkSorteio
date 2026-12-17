-- ============================================================
-- Votacao do dia do futebol (usa o mesmo projeto e a mesma senha do sorteio)
-- Cole no SQL Editor do Supabase e clique em Run. Pode rodar mais de uma vez.
-- Precisa que o supabase.sql do sorteio ja tenha sido rodado (usa _norm, _check e settings).
-- ============================================================

create table if not exists public.poll_votes (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  area text not null,
  name_key text not null unique,
  options jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.poll_votes enable row level security;

insert into public.settings (key, value) values
  ('poll_options', '[
    {"id":"seg1","day":"Segunda-feira","time":"18:00 às 19:00"},
    {"id":"seg2","day":"Segunda-feira","time":"21:30 às 23:00"},
    {"id":"ter1","day":"Terça-feira","time":"18:00 às 19:00"},
    {"id":"qua1","day":"Quarta-feira","time":"22:00 às 23:30"},
    {"id":"qui1","day":"Quinta-feira","time":"19:00 às 20:30"},
    {"id":"sex1","day":"Sexta-feira","time":"19:30"}
  ]'::jsonb),
  ('poll_open', 'true'::jsonb),
  ('poll_show_results', 'true'::jsonb)
on conflict (key) do nothing;

-- contagem de votos por opcao
create or replace function public._poll_counts() returns jsonb
language sql stable set search_path = public as $$
  select coalesce(jsonb_object_agg(k, c), '{}'::jsonb)
  from (
    select o as k, count(*) as c
    from poll_votes v, jsonb_array_elements_text(v.options) o
    group by o
  ) t
$$;
revoke all on function public._poll_counts() from public, anon, authenticated;

-- publica: opcoes, areas e (se liberado) resultado parcial
create or replace function public.poll_get() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_show boolean;
begin
  select coalesce((select (value #>> '{}')::boolean from settings where key = 'poll_show_results'), true) into v_show;
  return jsonb_build_object(
    'open', coalesce((select value from settings where key = 'poll_open'), 'true'::jsonb),
    'show', v_show,
    'options', coalesce((select value from settings where key = 'poll_options'), '[]'::jsonb),
    'areas', coalesce((select value from settings where key = 'areas'), '[]'::jsonb),
    'counts', case when v_show then _poll_counts() else null end,
    'total', case when v_show then (select count(*) from poll_votes) else null end
  );
end $$;

-- publica: registra (ou troca) o voto de uma pessoa; o mesmo nome conta uma vez so
create or replace function public.poll_vote(p_name text, p_area text, p_options jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_valid jsonb; v_sel jsonb; v_open boolean; v_areas jsonb;
begin
  select coalesce((select (value #>> '{}')::boolean from settings where key = 'poll_open'), true) into v_open;
  if not v_open then raise exception 'A votacao esta encerrada'; end if;
  if p_name is null or length(trim(p_name)) < 2 then raise exception 'Informe seu nome'; end if;
  if p_area is null or length(trim(p_area)) = 0 then raise exception 'Escolha sua area'; end if;
  select value into v_valid from settings where key = 'poll_options';
  select coalesce(jsonb_agg(distinct o), '[]'::jsonb) into v_sel
  from jsonb_array_elements_text(coalesce(p_options, '[]'::jsonb)) o
  where o in (select x ->> 'id' from jsonb_array_elements(coalesce(v_valid, '[]'::jsonb)) x);
  if jsonb_array_length(v_sel) = 0 then raise exception 'Marque pelo menos um horario'; end if;
  insert into poll_votes (name, area, name_key, options)
  values (left(trim(p_name), 80), left(trim(p_area), 80), _norm(p_name), v_sel)
  on conflict (name_key) do update
    set name = excluded.name, area = excluded.area, options = excluded.options, updated_at = now();
  return jsonb_build_object('ok', true, 'options', v_sel);
end $$;

-- organizador
create or replace function public.poll_admin_get(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  return jsonb_build_object(
    'config', jsonb_build_object(
      'open', coalesce((select value from settings where key = 'poll_open'), 'true'::jsonb),
      'show', coalesce((select value from settings where key = 'poll_show_results'), 'true'::jsonb),
      'options', coalesce((select value from settings where key = 'poll_options'), '[]'::jsonb),
      'areas', coalesce((select value from settings where key = 'areas'), '[]'::jsonb)
    ),
    'counts', _poll_counts(),
    'total', (select count(*) from poll_votes),
    'votes', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'area', area,
                'options', options, 'at', updated_at) order by updated_at desc) from poll_votes), '[]'::jsonb)
  );
end $$;

drop function if exists public.poll_admin_set(text, boolean, boolean, jsonb);
create or replace function public.poll_admin_set(p_pass text, p_open boolean, p_show boolean, p_options jsonb)
returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  if p_options is null or jsonb_typeof(p_options) <> 'array' or jsonb_array_length(p_options) = 0 then
    raise exception 'Cadastre pelo menos um horario';
  end if;
  insert into settings values ('poll_open', to_jsonb(coalesce(p_open, true)))
    on conflict (key) do update set value = excluded.value;
  insert into settings values ('poll_show_results', to_jsonb(coalesce(p_show, true)))
    on conflict (key) do update set value = excluded.value;
  insert into settings values ('poll_options', p_options)
    on conflict (key) do update set value = excluded.value;
end $$;

create or replace function public.poll_admin_delete(p_pass text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from poll_votes where id = p_id;
end $$;

create or replace function public.poll_admin_reset(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from poll_votes where id is not null;
end $$;
