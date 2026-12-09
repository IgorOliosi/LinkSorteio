-- ============================================================
-- Sorteio de fim de ano - banco de dados (Supabase)
-- Cole este arquivo inteiro em: Supabase > SQL Editor > New query > Run
-- ANTES de rodar, troque TROQUE_ESTA_SENHA (linha marcada) pela senha do organizador.
-- ============================================================

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.participants (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 80),
  area text not null check (char_length(area) between 1 and 80),
  name_key text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.settings (
  key text primary key,
  value jsonb not null
);

create table if not exists public.draw_result (
  id int primary key default 1 check (id = 1),
  winners jsonb not null,
  published boolean not null default false,
  created_at timestamptz not null default now()
);

-- Sem policies: ninguem le/escreve as tabelas direto. So pelas funcoes abaixo.
alter table public.participants enable row level security;
alter table public.settings enable row level security;
alter table public.draw_result enable row level security;

-- Configuracao inicial (premios e senha do organizador)
insert into public.settings (key, value) values
  ('open', 'true'::jsonb),
  ('areas', '[]'::jsonb),
  ('prizes', '[{"name":"Chocolate Dengo","qty":3},{"name":"Panetone Dengo","qty":3},{"name":"JBL Go","qty":2},{"name":"Fone de ouvido Soundcore","qty":1}]'::jsonb)
on conflict (key) do nothing;

insert into public.settings (key, value)
values ('admin_pass_hash', to_jsonb(extensions.crypt('TROQUE_ESTA_SENHA', extensions.gen_salt('bf'))))  -- <<< TROQUE A SENHA AQUI
on conflict (key) do nothing;

-- ---------- auxiliares (nao expostas) ----------
create or replace function public._norm(t text) returns text
language sql immutable as $$
  select lower(regexp_replace(
    translate(trim(t),
      'áàâãäéèêëíìîïóòôõöúùûüçñÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ',
      'aaaaaeeeeiiiiooooouuuucnAAAAAEEEEIIIIOOOOOUUUUCN'),
    '\s+', ' ', 'g'))
$$;

create or replace function public._check(p_pass text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  select value #>> '{}' into h from settings where key = 'admin_pass_hash';
  if h is null or p_pass is null or crypt(p_pass, h) <> h then
    raise exception 'Senha invalida';
  end if;
end $$;

revoke all on function public._check(text) from public, anon, authenticated;

-- ---------- publicas (qualquer pessoa) ----------
create or replace function public.get_public() returns jsonb
language sql security definer set search_path = public as $$
  select jsonb_build_object(
    'open', coalesce((select value from settings where key = 'open'), 'true'::jsonb),
    'areas', coalesce((select value from settings where key = 'areas'), '[]'::jsonb),
    'prizes', coalesce((select value from settings where key = 'prizes'), '[]'::jsonb),
    'result', (select winners from draw_result where published)
  )
$$;

create or replace function public.register(p_name text, p_area text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if (select value from settings where key = 'open') = 'false'::jsonb then
    raise exception 'Inscricoes encerradas';
  end if;
  if exists (select 1 from draw_result) then
    raise exception 'O sorteio ja foi realizado';
  end if;
  p_name := trim(coalesce(p_name, ''));
  p_area := trim(coalesce(p_area, ''));
  if p_name = '' or p_area = '' then
    raise exception 'Informe nome e area';
  end if;
  insert into participants (name, area, name_key)
  values (left(p_name, 80), left(p_area, 80), _norm(p_name))
  returning id into v_id;
  return v_id;
end $$;

-- ---------- organizador (exigem a senha) ----------
create or replace function public.admin_get(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  return jsonb_build_object(
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'area', area, 'created_at', created_at, 'dup', rn > 1
      ) order by created_at)
      from (
        select p.*, row_number() over (partition by name_key order by created_at desc) rn
        from participants p
      ) x
    ), '[]'::jsonb),
    'config', jsonb_build_object(
      'open', coalesce((select value from settings where key = 'open'), 'true'::jsonb),
      'areas', coalesce((select value from settings where key = 'areas'), '[]'::jsonb),
      'prizes', coalesce((select value from settings where key = 'prizes'), '[]'::jsonb)
    ),
    'result', (select jsonb_build_object('winners', winners, 'published', published) from draw_result)
  );
end $$;

create or replace function public.admin_set_config(p_pass text, p_open boolean, p_areas jsonb, p_prizes jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  insert into settings values ('open', to_jsonb(p_open)) on conflict (key) do update set value = excluded.value;
  insert into settings values ('areas', coalesce(p_areas, '[]'::jsonb)) on conflict (key) do update set value = excluded.value;
  insert into settings values ('prizes', coalesce(p_prizes, '[]'::jsonb)) on conflict (key) do update set value = excluded.value;
end $$;

create or replace function public.admin_delete(p_pass text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from participants where id = p_id;
end $$;

-- Mantem so a inscricao mais recente de cada nome (ignora maiusculas, acentos e espacos extras)
create or replace function public.admin_remove_dups(p_pass text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  perform _check(p_pass);
  with d as (
    select id, row_number() over (partition by name_key order by created_at desc) rn from participants
  ), del as (
    delete from participants where id in (select id from d where rn > 1) returning 1
  )
  select count(*) into n from del;
  return n;
end $$;

-- Sorteio feito no servidor, ignorando duplicatas. Fica "nao publicado" ate admin_publish.
create or replace function public.admin_draw(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_prizes jsonb; v_w jsonb;
begin
  perform _check(p_pass);
  if exists (select 1 from draw_result) then
    raise exception 'Ja existe um resultado. Apague antes de sortear de novo';
  end if;
  select value into v_prizes from settings where key = 'prizes';
  with pr as (
    select p.ord, p.elem ->> 'name' as pname
    from jsonb_array_elements(coalesce(v_prizes, '[]'::jsonb)) with ordinality p(elem, ord),
         generate_series(1, greatest(0, coalesce((p.elem ->> 'qty')::int, 0)))
  ), prs as (
    select pname, ord, row_number() over (order by random()) rn from pr
  ), pe as (
    select distinct on (name_key) id, name, area, name_key
    from participants order by name_key, created_at desc
  ), pes as (
    select id, name, area, row_number() over (order by random()) rn from pe
  ), j as (
    select pes.id, pes.name, pes.area, prs.pname, prs.ord from pes join prs on pes.rn = prs.rn
  )
  select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'area', area, 'prize', pname) order by ord, name)
  into v_w from j;
  if v_w is null then
    raise exception 'Sem inscritos ou sem premios cadastrados';
  end if;
  insert into draw_result (id, winners, published) values (1, v_w, false)
  on conflict (id) do update set winners = excluded.winners, published = false, created_at = now();
  return v_w;
end $$;

create or replace function public.admin_publish(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  update draw_result set published = true where id = 1;
end $$;

create or replace function public.admin_reset(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from draw_result where id = 1;
end $$;
